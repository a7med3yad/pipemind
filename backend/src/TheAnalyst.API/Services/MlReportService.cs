using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using TheAnalyst.API.Application.Abstraction;
using TheAnalyst.API.Common;
using TheAnalyst.API.Data;
using TheAnalyst.API.Domain;
using TheAnalyst.API.Domain.Enums;
using TheAnalyst.API.Dtos;

namespace TheAnalyst.API.Services;

public sealed class MlReportService : IMlReportService
{
    private readonly AppDbContext _db;
    private readonly IMlReportQueue _queue;
    private readonly IFileStorageService _storage;
    private readonly ILogger<MlReportService> _log;

    public MlReportService(
        AppDbContext db,
        IMlReportQueue queue,
        IFileStorageService storage,
        ILogger<MlReportService> log)
    {
        _db = db;
        _queue = queue;
        _storage = storage;
        _log = log;
    }

    public static string ComputeLangfuseTraceId(string seed)
    {
        var bytes = SHA256.HashData(Encoding.UTF8.GetBytes(seed));
        return Convert.ToHexString(bytes.AsSpan(0, 16)).ToLowerInvariant();
    }

    public async Task<MlExecutionReport> EnqueueForExperimentAsync(Experiment experiment, CancellationToken ct = default)
    {
        if (experiment.Status is not (ExperimentStatus.Completed or ExperimentStatus.Failed))
            throw new InvalidOperationException("Cannot generate an execution report before the AutoML experiment reaches a terminal state.");

        var execId = experiment.Id.ToString();
        var traceId = !string.IsNullOrWhiteSpace(experiment.LangfuseTraceId)
            ? experiment.LangfuseTraceId
            : (!string.IsNullOrWhiteSpace(experiment.PythonExperimentId)
                ? ComputeLangfuseTraceId(experiment.PythonExperimentId)
                : null);
        var sessionId = experiment.LangfuseSessionId ?? experiment.ThreadId;

        var existing = await _db.MlExecutionReports
            .FirstOrDefaultAsync(r => r.OwnerId == experiment.OwnerId && r.ServiceType == "AutoML" && r.ExecutionId == execId, ct);

        if (existing is not null)
        {
            if (existing.Status is MlExecutionReportStatus.Ready or MlExecutionReportStatus.Generating || existing.PendingGeneration)
                return existing;

            existing.ExecutionStatus = experiment.Status.ToString();
            existing.LangfuseTraceId ??= traceId;
            existing.LangfuseSessionId ??= sessionId;
            existing.Status = MlExecutionReportStatus.Generating;
            existing.PendingGeneration = true;
            existing.ErrorMessage = null;
            existing.NextRetryAt = null;
            await _db.SaveChangesAsync(ct);
            await _queue.EnqueueAsync(existing.Id, ct);
            return existing;
        }

        long? durMs = experiment.StartedAt.HasValue && experiment.CompletedAt.HasValue
            ? (long)Math.Max(0, (experiment.CompletedAt.Value - experiment.StartedAt.Value).TotalMilliseconds)
            : null;

        var reportName = $"{experiment.Name} — AutoML Execution Report";
        var report = new MlExecutionReport
        {
            ReportName = reportName.Length > 300 ? reportName[..300] : reportName,
            ServiceType = "AutoML",
            ExecutionId = execId,
            ExecutionStatus = experiment.Status.ToString(),
            ExperimentId = experiment.Id,
            DatasetId = experiment.DatasetId,
            OwnerId = experiment.OwnerId,
            LangfuseTraceId = traceId,
            LangfuseSessionId = sessionId,
            Status = MlExecutionReportStatus.Generating,
            PrimaryFormat = "pdf",
            AvailableFormats = "pdf,markdown",
            StartedAt = experiment.StartedAt ?? experiment.CreatedAt,
            CompletedAt = experiment.CompletedAt ?? DateTime.UtcNow,
            DurationMs = durMs,
            PendingGeneration = true,
        };

        return await InsertIdempotentlyAsync(report, ct);
    }

    public async Task<MlExecutionReport> EnqueueForAgentRunAsync(
        AgentRun run,
        Guid ownerId,
        Guid? datasetId,
        string? traceId,
        string? sessionId,
        string? modelName,
        string? conversationTitle,
        CancellationToken ct = default)
    {
        if (run.Status is not (AgentRunStatus.Completed or AgentRunStatus.Failed))
            throw new InvalidOperationException("Cannot generate an execution report while the agent run is still in progress.");

        var execId = run.Id.ToString();
        var existing = await _db.MlExecutionReports
            .FirstOrDefaultAsync(r => r.OwnerId == ownerId && r.ServiceType == "Chatbot" && r.ExecutionId == execId, ct);

        if (existing is not null)
            return existing;

        long? durMs = run.StartedAt.HasValue && run.CompletedAt.HasValue
            ? (long)Math.Max(0, (run.CompletedAt.Value - run.StartedAt.Value).TotalMilliseconds)
            : null;

        var titlePrefix = string.IsNullOrWhiteSpace(conversationTitle) ? "AI Copilot Query" : conversationTitle.Trim();
        var reportName = $"{titlePrefix} — Chatbot Execution Report";
        var report = new MlExecutionReport
        {
            ReportName = reportName.Length > 300 ? reportName[..300] : reportName,
            ServiceType = "Chatbot",
            ExecutionId = execId,
            ExecutionStatus = run.Status.ToString(),
            AgentRunId = run.Id,
            DatasetId = datasetId,
            OwnerId = ownerId,
            LangfuseTraceId = traceId ?? run.LangfuseTraceId,
            LangfuseSessionId = sessionId ?? run.LangfuseSessionId ?? run.ConversationId.ToString("N"),
            Status = MlExecutionReportStatus.Generating,
            PrimaryFormat = "pdf",
            AvailableFormats = "pdf,markdown",
            StartedAt = run.StartedAt ?? run.CreatedAt,
            CompletedAt = run.CompletedAt ?? DateTime.UtcNow,
            DurationMs = durMs,
            PendingGeneration = true,
        };

        return await InsertIdempotentlyAsync(report, ct);
    }

    public async Task<MlExecutionReport> EnqueueForProcessingJobAsync(
        ProcessingJob job,
        Guid ownerId,
        string? datasetName,
        string? traceId = null,
        CancellationToken ct = default)
    {
        if (job.Status is not (ProcessingJobStatus.Completed or ProcessingJobStatus.Failed))
            throw new InvalidOperationException("Cannot generate an execution report before the processing job reaches a terminal state.");

        var serviceType = job.JobType switch
        {
            ProcessingJobType.Forecasting => "Forecasting",
            ProcessingJobType.AnomalyDetection => "AnomalyDetection",
            ProcessingJobType.Cleaning => "Cleaning",
            ProcessingJobType.Profiling => "Profiling",
            _ => "Analytics"
        };

        var execId = job.Id.ToString();
        var existing = await _db.MlExecutionReports
            .FirstOrDefaultAsync(r => r.OwnerId == ownerId && r.ServiceType == serviceType && r.ExecutionId == execId, ct);
        if (existing is not null)
            return existing;

        long? durMs = job.StartedAt.HasValue && job.CompletedAt.HasValue
            ? (long)Math.Max(0, (job.CompletedAt.Value - job.StartedAt.Value).TotalMilliseconds)
            : null;

        var dsLabel = string.IsNullOrWhiteSpace(datasetName) ? "Dataset" : datasetName.Trim();
        var reportName = $"{dsLabel} — {serviceType} Execution Report";
        var report = new MlExecutionReport
        {
            ReportName = reportName.Length > 300 ? reportName[..300] : reportName,
            ServiceType = serviceType,
            ExecutionId = execId,
            ExecutionStatus = job.Status.ToString(),
            ProcessingJobId = job.Id,
            DatasetId = job.DatasetId,
            OwnerId = ownerId,
            LangfuseTraceId = traceId,
            LangfuseSessionId = job.CorrelationId,
            Status = MlExecutionReportStatus.Generating,
            PrimaryFormat = "pdf",
            AvailableFormats = "pdf,markdown",
            StartedAt = job.StartedAt ?? job.CreatedAt,
            CompletedAt = job.CompletedAt ?? DateTime.UtcNow,
            DurationMs = durMs,
            PendingGeneration = true,
        };

        return await InsertIdempotentlyAsync(report, ct);
    }

    private async Task<MlExecutionReport> InsertIdempotentlyAsync(MlExecutionReport report, CancellationToken ct)
    {
        _db.MlExecutionReports.Add(report);
        try
        {
            await _db.SaveChangesAsync(ct);
        }
        catch (DbUpdateException ex)
        {
            _log.LogInformation(ex, "Concurrent report insert detected for {ServiceType}/{ExecutionId}; returning existing record.",
                report.ServiceType, report.ExecutionId);
            _db.Entry(report).State = EntityState.Detached;
            var existing = await _db.MlExecutionReports
                .FirstAsync(r => r.OwnerId == report.OwnerId && r.ServiceType == report.ServiceType && r.ExecutionId == report.ExecutionId, ct);
            return existing;
        }

        await _queue.EnqueueAsync(report.Id, ct);
        return report;
    }

    public async Task<PagedResponse<MlExecutionReportSummaryDto>> ListAsync(
        Guid userId,
        string? search,
        string? serviceType,
        string? status,
        DateTime? fromUtc,
        DateTime? toUtc,
        int page,
        int pageSize,
        CancellationToken ct)
    {
        var query = _db.MlExecutionReports.AsNoTracking().Where(r => r.OwnerId == userId);

        if (!string.IsNullOrWhiteSpace(search))
        {
            var term = search.Trim().ToLowerInvariant();
            query = query.Where(r =>
                r.ReportName.ToLower().Contains(term) ||
                r.ServiceType.ToLower().Contains(term) ||
                r.ExecutionId.ToLower().Contains(term) ||
                (r.LangfuseTraceId != null && r.LangfuseTraceId.ToLower().Contains(term)));
        }

        if (!string.IsNullOrWhiteSpace(serviceType) && !string.Equals(serviceType, "All", StringComparison.OrdinalIgnoreCase))
        {
            var svc = serviceType.Trim();
            query = query.Where(r => r.ServiceType == svc);
        }

        if (!string.IsNullOrWhiteSpace(status) &&
            !string.Equals(status, "All", StringComparison.OrdinalIgnoreCase) &&
            Enum.TryParse<MlExecutionReportStatus>(status.Trim(), true, out var parsedStatus))
        {
            query = query.Where(r => r.Status == parsedStatus);
        }

        if (fromUtc.HasValue)
            query = query.Where(r => (r.GeneratedAt ?? r.CreatedAt) >= fromUtc.Value);

        if (toUtc.HasValue)
            query = query.Where(r => (r.GeneratedAt ?? r.CreatedAt) <= toUtc.Value);

        var total = await query.CountAsync(ct);
        var rows = await query
            .OrderByDescending(r => r.GeneratedAt ?? r.CreatedAt)
            .ThenByDescending(r => r.CreatedAt)
            .Skip((page - 1) * pageSize)
            .Take(pageSize)
            .ToListAsync(ct);

        return new PagedResponse<MlExecutionReportSummaryDto>
        {
            Items = rows.Select(MapSummary).ToList(),
            Page = page,
            PageSize = pageSize,
            TotalCount = total,
        };
    }

    public async Task<(MlExecutionReport? Report, bool Forbidden)> GetAuthorizedAsync(Guid userId, Guid reportId, CancellationToken ct)
    {
        var report = await _db.MlExecutionReports.AsNoTracking().FirstOrDefaultAsync(r => r.Id == reportId, ct);
        if (report is null) return (null, false);
        if (report.OwnerId != userId) return (null, true);
        return (report, false);
    }

    public async Task<(MlExecutionReport? Report, bool Forbidden, MlExecutionReportPreviewResponse? Preview)> GetPreviewAsync(
        Guid userId, Guid reportId, CancellationToken ct)
    {
        var (report, forbidden) = await GetAuthorizedAsync(userId, reportId, ct);
        if (forbidden || report is null)
            return (report, forbidden, null);

        object? structured = null;
        if (!string.IsNullOrWhiteSpace(report.ReportPayloadJson))
        {
            try
            {
                structured = JsonSerializer.Deserialize<JsonElement>(report.ReportPayloadJson);
            }
            catch
            {
                structured = null;
            }
        }

        string? markdownPreview = null;
        if (report.Status == MlExecutionReportStatus.Ready &&
            !string.IsNullOrWhiteSpace(report.MarkdownStorageKey) &&
            await _storage.ExistsAsync(report.MarkdownStorageKey, ct))
        {
            await using var stream = await _storage.GetFileStreamAsync(report.MarkdownStorageKey, ct);
            using var reader = new StreamReader(stream, Encoding.UTF8);
            markdownPreview = await reader.ReadToEndAsync(ct);
        }

        var preview = new MlExecutionReportPreviewResponse(
            report.Id,
            report.ReportName,
            report.ServiceType,
            report.ExecutionId,
            report.ExecutionStatus,
            report.Status.ToString(),
            report.LangfuseTraceId,
            report.LangfuseSessionId,
            report.LangfuseTraceStatus,
            report.GeneratedAt,
            SplitFormats(report.AvailableFormats),
            report.ErrorMessage,
            structured,
            markdownPreview);

        return (report, false, preview);
    }

    public async Task<(Stream? Stream, string? ContentType, string? FileName, MlExecutionReport? Report, bool Forbidden, string? Error)> OpenDownloadStreamAsync(
        Guid userId, Guid reportId, string format, CancellationToken ct)
    {
        var (report, forbidden) = await GetAuthorizedAsync(userId, reportId, ct);
        if (forbidden)
            return (null, null, null, null, true, "You are not authorized to access this report.");
        if (report is null)
            return (null, null, null, null, false, "Report not found.");

        if (report.Status != MlExecutionReportStatus.Ready)
            return (null, null, null, report, false, $"Report is currently '{report.Status}' and is not ready for download.");

        var normalizedFormat = (format ?? "pdf").Trim().ToLowerInvariant();
        if (normalizedFormat is not ("pdf" or "markdown" or "md"))
            return (null, null, null, report, false, $"Unsupported report format '{format}'. Supported formats: pdf, markdown.");

        var isPdf = normalizedFormat == "pdf";
        var key = isPdf ? report.PdfStorageKey : report.MarkdownStorageKey;
        var contentType = isPdf ? "application/pdf" : "text/markdown; charset=utf-8";
        var ext = isPdf ? "pdf" : "md";
        var safeTitle = S3FileStorageService.SanitizeFileName(report.ReportName);
        var fileName = $"{safeTitle}.{ext}";

        if (string.IsNullOrWhiteSpace(key) || !await _storage.ExistsAsync(key, ct))
            return (null, null, null, report, false, $"Report {ext.ToUpperInvariant()} file is missing from storage. Retry generation to recreate it.");

        var stream = await _storage.GetFileStreamAsync(key, ct);
        return (stream, contentType, fileName, report, false, null);
    }

    public async Task<(MlExecutionReport? Report, bool Forbidden)> RetryAsync(Guid userId, Guid reportId, CancellationToken ct)
    {
        var report = await _db.MlExecutionReports.FirstOrDefaultAsync(r => r.Id == reportId, ct);
        if (report is null) return (null, false);
        if (report.OwnerId != userId) return (null, true);

        if (report.PendingGeneration && report.LeaseExpiresAt > DateTime.UtcNow)
            return (report, false);

        report.Status = MlExecutionReportStatus.Generating;
        report.PendingGeneration = true;
        report.ErrorMessage = null;
        report.LeaseOwner = null;
        report.LeaseExpiresAt = null;
        report.NextRetryAt = null;
        report.RetryCount = 0;
        await _db.SaveChangesAsync(ct);

        await _queue.EnqueueAsync(report.Id, ct);
        return (report, false);
    }

    public static MlExecutionReportSummaryDto MapSummary(MlExecutionReport r) =>
        new(
            r.Id,
            r.ReportName,
            r.ServiceType,
            r.ExecutionId,
            r.ExecutionStatus,
            r.LangfuseTraceId,
            r.LangfuseSessionId,
            r.LangfuseTraceStatus,
            r.Status.ToString(),
            r.GeneratedAt,
            SplitFormats(r.AvailableFormats),
            r.DurationMs,
            r.DatasetId,
            r.ErrorMessage,
            r.CreatedAt);

    private static List<string> SplitFormats(string? raw) =>
        string.IsNullOrWhiteSpace(raw)
            ? ["pdf"]
            : raw.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries).ToList();
}
