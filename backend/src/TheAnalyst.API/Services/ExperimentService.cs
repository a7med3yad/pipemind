using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using TheAnalyst.API.Application.Abstraction;
using TheAnalyst.API.Data;
using TheAnalyst.API.Domain;
using TheAnalyst.API.Domain.Enums;

namespace TheAnalyst.API.Services;

public sealed class ExperimentService : IExperimentService
{
    private readonly AppDbContext _db;
    private readonly IExperimentQueue _queue;
    private readonly IAiServiceClient _ai;
    private readonly IFileStorageService _storage;

    public ExperimentService(AppDbContext db, IExperimentQueue queue, IAiServiceClient ai, IFileStorageService storage)
    {
        _db = db;
        _queue = queue;
        _ai = ai;
        _storage = storage;
    }

    public async Task<Experiment> CreateAndEnqueueAsync(Guid ownerId, Guid datasetId, string name, string objective, CancellationToken ct)
    {
        var dataset = await _db.Datasets.AsNoTracking()
            .FirstOrDefaultAsync(d => d.Id == datasetId && d.OwnerId == ownerId, ct)
            ?? throw new KeyNotFoundException("Dataset not found.");

        if (dataset.Status == DatasetStatus.Failed)
            throw new InvalidOperationException("Dataset failed profiling and cannot run AutoML experiments.");

        var id = Guid.NewGuid();
        var suffix = id.ToString("N")[..12];
        var experiment = new Experiment
        {
            Id = id,
            OwnerId = ownerId,
            DatasetId = datasetId,
            Name = name.Trim(),
            Objective = objective.Trim(),
            Status = ExperimentStatus.Pending,
            PendingKind = "Start",
            MaxRetries = 2,
            ThreadId = $"thr-{suffix}",
            PythonExperimentId = $"exp-{suffix}",
            StartedAt = DateTime.UtcNow
        };

        _db.Experiments.Add(experiment);
        await _db.SaveChangesAsync(ct);

        await _queue.EnqueueAsync(new ExperimentWorkItem(experiment.Id, ownerId, ExperimentWorkKind.Start), ct);
        return experiment;
    }

    public async Task<(List<Experiment> Items, int TotalCount)> ListAsync(Guid ownerId, int page, int pageSize, CancellationToken ct)
    {
        var query = _db.Experiments.AsNoTracking().Where(e => e.OwnerId == ownerId);
        var total = await query.CountAsync(ct);
        var items = await query
            .OrderByDescending(e => e.CreatedAt)
            .Skip((page - 1) * pageSize)
            .Take(pageSize)
            .ToListAsync(ct);
        return (items, total);
    }

    public async Task<Experiment?> GetAsync(Guid ownerId, Guid experimentId, CancellationToken ct) =>
        await _db.Experiments.AsNoTracking()
            .FirstOrDefaultAsync(e => e.Id == experimentId && e.OwnerId == ownerId, ct);

    public async Task<Experiment?> GetLiveAsync(Guid ownerId, Guid experimentId, CancellationToken ct)
    {
        var exp = await _db.Experiments.AsNoTracking()
            .FirstOrDefaultAsync(e => e.Id == experimentId && e.OwnerId == ownerId, ct);
        if (exp is null || exp.Status == ExperimentStatus.Cancelled)
            return exp;

        var needsLive = exp.Status is not (ExperimentStatus.Completed or ExperimentStatus.Failed)
            || string.IsNullOrWhiteSpace(exp.LogsJson)
            || !exp.LogsJson.Contains("\"workflow\"", StringComparison.Ordinal);

        if (!needsLive)
            return exp;

        try
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(5));
            var liveJson = await _ai.GetAutoMlStatusAsync(exp.ThreadId, timeoutCts.Token);
            ApplyLiveSnapshotInMemory(exp, liveJson);
        }
        catch
        {
            // Fall back to persisted DB state if Python has not created the thread yet or is temporarily busy.
        }
        return exp;
    }

    public static void ApplyLiveSnapshotInMemory(Experiment exp, string snapshotJson)
    {
        using var doc = JsonDocument.Parse(snapshotJson);
        var root = doc.RootElement;
        var stage = root.TryGetProperty("stage", out var st) && st.ValueKind == JsonValueKind.String
            ? st.GetString()
            : null;
        var rawStatus = root.TryGetProperty("raw_status", out var rs) && rs.ValueKind == JsonValueKind.String
            ? rs.GetString()
            : null;

        // Avoid flickering back to AwaitingApproval while a queued Resume job is waiting to invoke Python.
        var resumeQueued = string.Equals(exp.PendingKind, "Resume", StringComparison.OrdinalIgnoreCase);
        if (resumeQueued && string.Equals(stage, "AwaitingApproval", StringComparison.OrdinalIgnoreCase) &&
            !string.Equals(rawStatus, "running", StringComparison.OrdinalIgnoreCase))
        {
            return;
        }

        if (root.TryGetProperty("experiment_id", out var eid) && eid.ValueKind == JsonValueKind.String)
            exp.PythonExperimentId = eid.GetString();
        if (root.TryGetProperty("run_id", out var rid) && rid.ValueKind == JsonValueKind.String)
            exp.PythonRunId = rid.GetString();
        if (root.TryGetProperty("langfuse_trace_id", out var ltid) && ltid.ValueKind == JsonValueKind.String)
            exp.LangfuseTraceId = ltid.GetString();
        else if (!string.IsNullOrWhiteSpace(exp.PythonExperimentId) && string.IsNullOrWhiteSpace(exp.LangfuseTraceId))
            exp.LangfuseTraceId = MlReportService.ComputeLangfuseTraceId(exp.PythonExperimentId);
        if (root.TryGetProperty("langfuse_session_id", out var lsid) && lsid.ValueKind == JsonValueKind.String)
            exp.LangfuseSessionId = lsid.GetString();
        else if (string.IsNullOrWhiteSpace(exp.LangfuseSessionId))
            exp.LangfuseSessionId = exp.ThreadId;
        if (root.TryGetProperty("current_node", out var cn) && cn.ValueKind == JsonValueKind.String)
            exp.CurrentNode = cn.GetString();
        if (root.TryGetProperty("task_type", out var tt) && tt.ValueKind == JsonValueKind.String)
            exp.TaskType = tt.GetString();
        if (root.TryGetProperty("target_column", out var tc) && tc.ValueKind == JsonValueKind.String)
            exp.TargetColumn = tc.GetString();

        if (!string.IsNullOrWhiteSpace(stage) && Enum.TryParse<ExperimentStatus>(stage, true, out var parsed))
        {
            // Never downgrade terminal DB status unless DB hasn't synced yet.
            if (exp.Status is not (ExperimentStatus.Completed or ExperimentStatus.Failed or ExperimentStatus.Cancelled))
                exp.Status = parsed;
        }

        if (!resumeQueued)
        {
            exp.PendingInterruptJson = root.TryGetProperty("pending_interrupt", out var pi) && pi.ValueKind != JsonValueKind.Null
                ? pi.GetRawText()
                : null;
        }

        if (root.TryGetProperty("final_result", out var fr) && fr.ValueKind == JsonValueKind.Object)
        {
            exp.ResultsJson = fr.GetRawText();
            if (fr.TryGetProperty("primary_metric", out var pm) && pm.ValueKind == JsonValueKind.String)
                exp.PrimaryMetric = pm.GetString();
        }
        if (root.TryGetProperty("report", out var rep) && rep.ValueKind == JsonValueKind.Object)
            exp.ReportJson = rep.GetRawText();

        var hasTrace = root.TryGetProperty("trace", out var tr) && tr.ValueKind == JsonValueKind.Array;
        var hasWorkflow = root.TryGetProperty("workflow", out var wf) && wf.ValueKind == JsonValueKind.Object;
        var hasArtifacts = root.TryGetProperty("artifacts", out var arts) && arts.ValueKind == JsonValueKind.Array;
        if (hasTrace || hasWorkflow || hasArtifacts)
        {
            exp.LogsJson = JsonSerializer.Serialize(new
            {
                trace = hasTrace ? tr : (JsonElement?)null,
                errors = root.TryGetProperty("errors", out var errs) ? errs : (JsonElement?)null,
                workflow_error = root.TryGetProperty("workflow_error", out var werr) ? werr : (JsonElement?)null,
                workflow = hasWorkflow ? wf : (JsonElement?)null,
                artifacts = hasArtifacts ? arts : (JsonElement?)null
            });
        }
    }

    public async Task<Experiment> SubmitApprovalAsync(
        Guid ownerId, Guid experimentId, bool approved, string? correction, List<string>? answers, CancellationToken ct)
    {
        var exp = await _db.Experiments.FirstOrDefaultAsync(e => e.Id == experimentId && e.OwnerId == ownerId, ct)
            ?? throw new KeyNotFoundException("Experiment not found.");

        if (exp.Status == ExperimentStatus.Cancelled)
            throw new InvalidOperationException("Cancelled experiments cannot be approved.");
        if (exp.Status == ExperimentStatus.Completed)
            throw new InvalidOperationException("Experiment is already completed.");

        object decision;
        if (answers is { Count: > 0 })
        {
            decision = answers;
        }
        else if (!approved && !string.IsNullOrWhiteSpace(correction))
        {
            decision = new { approved = false, correction = correction.Trim() };
        }
        else
        {
            decision = new { approved };
        }

        var decisionJson = JsonSerializer.Serialize(decision);
        exp.Status = ExperimentStatus.Planning;
        exp.PendingInterruptJson = null;
        exp.PendingKind = "Resume";
        exp.PendingDecisionJson = decisionJson;
        exp.PendingRetryFailed = false;
        exp.LeaseOwner = null;
        exp.LeaseExpiresAt = null;
        exp.RetryCount = 0;
        await _db.SaveChangesAsync(ct);

        await _queue.EnqueueAsync(
            new ExperimentWorkItem(exp.Id, ownerId, ExperimentWorkKind.Resume, decisionJson),
            ct);
        return exp;
    }

    public async Task<Experiment> EnqueueResumeAsync(Guid ownerId, Guid experimentId, object? decision, bool retryFailed, CancellationToken ct)
    {
        var exp = await _db.Experiments.FirstOrDefaultAsync(e => e.Id == experimentId && e.OwnerId == ownerId, ct)
            ?? throw new KeyNotFoundException("Experiment not found.");

        if (exp.Status is ExperimentStatus.Cancelled or ExperimentStatus.Completed)
            throw new InvalidOperationException($"Experiment in state '{exp.Status}' cannot be resumed.");

        var decisionJson = decision is null ? null : JsonSerializer.Serialize(decision);
        exp.Status = ExperimentStatus.Executing;
        exp.ErrorMessage = null;
        exp.PendingKind = "Resume";
        exp.PendingDecisionJson = decisionJson;
        exp.PendingRetryFailed = retryFailed;
        exp.LeaseOwner = null;
        exp.LeaseExpiresAt = null;
        exp.RetryCount = 0;
        await _db.SaveChangesAsync(ct);

        await _queue.EnqueueAsync(new ExperimentWorkItem(exp.Id, ownerId, ExperimentWorkKind.Resume, decisionJson, retryFailed), ct);
        return exp;
    }

    public async Task<Experiment> CancelAsync(Guid ownerId, Guid experimentId, CancellationToken ct)
    {
        var exp = await _db.Experiments.FirstOrDefaultAsync(e => e.Id == experimentId && e.OwnerId == ownerId, ct)
            ?? throw new KeyNotFoundException("Experiment not found.");

        if (exp.Status == ExperimentStatus.Completed)
            throw new InvalidOperationException("Completed experiments cannot be cancelled.");

        exp.Status = ExperimentStatus.Cancelled;
        exp.PendingKind = null;
        exp.LeaseOwner = null;
        exp.LeaseExpiresAt = null;
        exp.CanceledAt = DateTime.UtcNow;
        exp.CompletedAt = DateTime.UtcNow;
        await _db.SaveChangesAsync(ct);
        return exp;
    }

    public async Task<object?> GetLogsAsync(Guid ownerId, Guid experimentId, CancellationToken ct)
    {
        var exp = await _db.Experiments.AsNoTracking()
            .FirstOrDefaultAsync(e => e.Id == experimentId && e.OwnerId == ownerId, ct)
            ?? throw new KeyNotFoundException("Experiment not found.");

        try
        {
            var liveJson = await _ai.GetAutoMlLogsAsync(exp.ThreadId, ct);
            return JsonSerializer.Deserialize<JsonElement>(liveJson);
        }
        catch
        {
            return string.IsNullOrWhiteSpace(exp.LogsJson)
                ? new { thread_id = exp.ThreadId, stage = exp.Status.ToString(), trace = Array.Empty<string>(), errors = Array.Empty<string>() }
                : JsonSerializer.Deserialize<JsonElement>(exp.LogsJson);
        }
    }

    private static readonly HashSet<string> AllowedArtifactKinds = new(StringComparer.OrdinalIgnoreCase)
    {
        "report_md", "report_pdf", "bundle", "model", "manifest", "results"
    };

    public async Task<(byte[] Bytes, string ContentType, string FileName)> DownloadReportAsync(
        Guid ownerId, Guid experimentId, string artifactKind, CancellationToken ct)
    {
        if (!AllowedArtifactKinds.Contains(artifactKind))
            throw new ArgumentException($"Unsupported artifact kind '{artifactKind}'.");

        var exp = await _db.Experiments.AsNoTracking()
            .FirstOrDefaultAsync(e => e.Id == experimentId && e.OwnerId == ownerId, ct)
            ?? throw new KeyNotFoundException("Experiment not found.");

        if (string.Equals(artifactKind, "report_pdf", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(exp.ReportPdfStorageKey) &&
            await _storage.ExistsAsync(exp.ReportPdfStorageKey, ct))
        {
            await using var stream = await _storage.GetFileStreamAsync(exp.ReportPdfStorageKey, ct);
            using var ms = new MemoryStream();
            await stream.CopyToAsync(ms, ct);
            return (ms.ToArray(), "application/pdf", $"{S3FileStorageService.SanitizeFileName(exp.Name)}_report.pdf");
        }

        if (string.Equals(artifactKind, "bundle", StringComparison.OrdinalIgnoreCase) &&
            !string.IsNullOrWhiteSpace(exp.ArtifactStorageKey) &&
            await _storage.ExistsAsync(exp.ArtifactStorageKey, ct))
        {
            await using var stream = await _storage.GetFileStreamAsync(exp.ArtifactStorageKey, ct);
            using var ms = new MemoryStream();
            await stream.CopyToAsync(ms, ct);
            return (ms.ToArray(), "application/zip", $"{S3FileStorageService.SanitizeFileName(exp.Name)}_bundle.zip");
        }

        return await _ai.DownloadAutoMlArtifactAsync(exp.ThreadId, artifactKind, ct);
    }
}
