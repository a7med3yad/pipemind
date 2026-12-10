using System.Text;
using System.Text.Json;
using System.Threading.Channels;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Options;
using TheAnalyst.API.Application.Abstraction;
using TheAnalyst.API.Configuration;
using TheAnalyst.API.Data;
using TheAnalyst.API.Domain;
using TheAnalyst.API.Domain.Enums;

namespace TheAnalyst.API.Services;

public sealed class MlReportBackgroundService : BackgroundService, IMlReportQueue
{
    private readonly Channel<Guid> _channel = Channel.CreateUnbounded<Guid>();
    private readonly IServiceScopeFactory _scopes;
    private readonly BackgroundJobsOptions _jobsOptions;
    private readonly StorageOptions _storageOptions;
    private readonly PrometheusApiMetrics _apiMetrics;
    private readonly ILogger<MlReportBackgroundService> _log;
    private readonly string _workerId = $"{Environment.MachineName}-rep-{Guid.NewGuid().ToString("N")[..8]}";

    public MlReportBackgroundService(
        IServiceScopeFactory scopes,
        IOptions<BackgroundJobsOptions> jobsOptions,
        IOptions<StorageOptions> storageOptions,
        PrometheusApiMetrics apiMetrics,
        ILogger<MlReportBackgroundService> log)
    {
        _scopes = scopes;
        _jobsOptions = jobsOptions.Value;
        _storageOptions = storageOptions.Value;
        _apiMetrics = apiMetrics;
        _log = log;
    }

    public ValueTask EnqueueAsync(Guid reportId, CancellationToken ct = default) =>
        _channel.Writer.WriteAsync(reportId, ct);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!_jobsOptions.Enabled)
        {
            _log.LogInformation("ML report background worker disabled via Jobs:Enabled=false.");
            return;
        }

        var pollDelay = TimeSpan.FromSeconds(Math.Clamp(_jobsOptions.PollIntervalSeconds, 1, 60));

        while (!stoppingToken.IsCancellationRequested)
        {
            try
            {
                bool didWork;
                do
                {
                    didWork = await ClaimAndProcessNextAsync(stoppingToken);
                } while (didWork && !stoppingToken.IsCancellationRequested);
            }
            catch (OperationCanceledException) when (stoppingToken.IsCancellationRequested)
            {
                break;
            }
            catch (Exception ex)
            {
                _log.LogError(ex, "Unhandled error in ML report generation worker loop");
            }

            using var delayCts = CancellationTokenSource.CreateLinkedTokenSource(stoppingToken);
            delayCts.CancelAfter(pollDelay);
            try
            {
                if (await _channel.Reader.WaitToReadAsync(delayCts.Token))
                {
                    while (_channel.Reader.TryRead(out _)) { }
                }
            }
            catch (OperationCanceledException) when (!stoppingToken.IsCancellationRequested)
            {
                // Poll timer elapsed
            }
        }
    }

    internal async Task<bool> ClaimAndProcessNextAsync(CancellationToken ct)
    {
        using var scope = _scopes.CreateScope();
        var db = scope.ServiceProvider.GetRequiredService<AppDbContext>();
        var ai = scope.ServiceProvider.GetRequiredService<IAiServiceClient>();
        var storage = scope.ServiceProvider.GetRequiredService<IFileStorageService>();

        var now = DateTime.UtcNow;
        var leaseDuration = TimeSpan.FromSeconds(Math.Clamp(_jobsOptions.LeaseSeconds, 30, 600));

        var candidate = await db.MlExecutionReports
            .AsNoTracking()
            .Where(r =>
                r.PendingGeneration &&
                (r.NextRetryAt == null || r.NextRetryAt <= now) &&
                (r.LeaseOwner == null || r.LeaseExpiresAt < now))
            .OrderBy(r => r.CreatedAt)
            .Select(r => new { r.Id })
            .FirstOrDefaultAsync(ct);

        if (candidate is null)
            return false;

        if (db.Database.IsRelational())
        {
            var claimed = await db.MlExecutionReports
                .Where(r =>
                    r.Id == candidate.Id &&
                    r.PendingGeneration &&
                    (r.LeaseOwner == null || r.LeaseExpiresAt < now))
                .ExecuteUpdateAsync(s => s
                    .SetProperty(r => r.LeaseOwner, _workerId)
                    .SetProperty(r => r.LeaseExpiresAt, now.Add(leaseDuration)), ct);

            if (claimed == 0)
                return false;
        }
        else
        {
            var tracked = await db.MlExecutionReports.FirstOrDefaultAsync(r => r.Id == candidate.Id, ct);
            if (tracked is null || (tracked.LeaseOwner != null && tracked.LeaseExpiresAt >= now))
                return false;
            tracked.LeaseOwner = _workerId;
            tracked.LeaseExpiresAt = now.Add(leaseDuration);
            await db.SaveChangesAsync(ct);
        }

        var report = await db.MlExecutionReports
            .IgnoreQueryFilters()
            .Include(r => r.Dataset)
            .Include(r => r.Experiment)
            .Include(r => r.AgentRun)
                .ThenInclude(ar => ar!.Conversation)
            .Include(r => r.AgentRun)
                .ThenInclude(ar => ar!.ToolExecutions)
            .Include(r => r.ProcessingJob)
            .FirstOrDefaultAsync(r => r.Id == candidate.Id, ct);

        if (report is null)
            return false;

        await ProcessClaimedReportAsync(db, ai, storage, report, ct);
        return true;
    }

    internal async Task ProcessClaimedReportAsync(
        AppDbContext db,
        IAiServiceClient ai,
        IFileStorageService storage,
        MlExecutionReport report,
        CancellationToken ct)
    {
        try
        {
            var payload = BuildRenderPayload(report);
            var payloadJson = JsonSerializer.Serialize(payload);
            var renderedRaw = await ai.RenderExecutionReportAsync(payloadJson, ct);

            using var doc = JsonDocument.Parse(renderedRaw);
            var root = doc.RootElement;
            if (!root.TryGetProperty("structured", out var structuredEl) ||
                !root.TryGetProperty("markdown", out var mdEl) ||
                !root.TryGetProperty("pdf_base64", out var pdfB64El))
            {
                throw new InvalidDataException("AI service returned an incomplete execution report payload.");
            }

            var markdownText = mdEl.GetString() ?? "";
            var pdfBytes = Convert.FromBase64String(pdfB64El.GetString() ?? "");
            if (pdfBytes.Length == 0)
                throw new InvalidDataException("Generated PDF report was empty.");

            var safePrefix = S3FileStorageService.SanitizeFileName(report.ReportName);
            await using var pdfMs = new MemoryStream(pdfBytes);
            var pdfKey = await storage.SaveObjectAsync(
                _storageOptions.ReportsPrefix, report.OwnerId, report.Id, $"{safePrefix}.pdf", pdfMs, ct);

            await using var mdMs = new MemoryStream(Encoding.UTF8.GetBytes(markdownText));
            var mdKey = await storage.SaveObjectAsync(
                _storageOptions.ReportsPrefix, report.OwnerId, report.Id, $"{safePrefix}.md", mdMs, ct);

            string? traceStatus = null;
            string? langfuseSnapshotJson = null;
            if (structuredEl.TryGetProperty("langfuse_observability", out var lfEl) && lfEl.ValueKind == JsonValueKind.Object)
            {
                langfuseSnapshotJson = lfEl.GetRawText();
                if (lfEl.TryGetProperty("trace_status", out var tsEl) && tsEl.ValueKind == JsonValueKind.String)
                    traceStatus = tsEl.GetString();
            }

            report.PdfStorageKey = pdfKey;
            report.MarkdownStorageKey = mdKey;
            report.ReportPayloadJson = structuredEl.GetRawText();
            report.LangfuseSnapshotJson = langfuseSnapshotJson;
            report.LangfuseTraceStatus = traceStatus ?? "unavailable";
            report.AvailableFormats = "pdf,markdown";
            report.Status = MlExecutionReportStatus.Ready;
            report.GeneratedAt ??= DateTime.UtcNow;
            report.ErrorMessage = null;
            report.LeaseOwner = null;
            report.LeaseExpiresAt = null;

            // If Langfuse trace was temporarily delayed ("not_found") on the first pass,
            // schedule one background trace-enrichment refresh without blocking Ready access.
            if (!string.IsNullOrWhiteSpace(report.LangfuseTraceId) &&
                string.Equals(traceStatus, "not_found", StringComparison.OrdinalIgnoreCase) &&
                report.RetryCount == 0)
            {
                report.PendingGeneration = true;
                report.RetryCount = 1;
                report.NextRetryAt = DateTime.UtcNow.AddSeconds(12);
            }
            else
            {
                report.PendingGeneration = false;
                report.NextRetryAt = null;
            }

            await db.SaveChangesAsync(ct);
            _apiMetrics.RecordMlReportGenerated(report.ServiceType, "ready");
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (Exception ex)
        {
            _log.LogError(ex, "ML report generation failed for Report {ReportId} (attempt {Retry}/{Max})",
                report.Id, report.RetryCount + 1, report.MaxRetries);

            report.RetryCount++;
            report.LeaseOwner = null;
            report.LeaseExpiresAt = null;

            if (report.RetryCount <= report.MaxRetries && report.Status != MlExecutionReportStatus.Ready)
            {
                report.PendingGeneration = true;
                report.Status = MlExecutionReportStatus.Generating;
                report.NextRetryAt = DateTime.UtcNow.AddSeconds(Math.Min(60, 5 * report.RetryCount));
                report.ErrorMessage = $"Retry {report.RetryCount}/{report.MaxRetries} scheduled: {Truncate(ex.Message, 1500)}";
            }
            else
            {
                report.PendingGeneration = false;
                report.NextRetryAt = null;
                if (report.Status != MlExecutionReportStatus.Ready)
                {
                    report.Status = MlExecutionReportStatus.Failed;
                    report.ErrorMessage = Truncate(ex.Message, 1900);
                    _apiMetrics.RecordMlReportGenerated(report.ServiceType, "failed");
                }
            }

            await db.SaveChangesAsync(ct);
        }
    }

    private static object BuildRenderPayload(MlExecutionReport report)
    {
        object? datasetPayload = report.Dataset is null
            ? null
            : new
            {
                id = report.Dataset.Id,
                name = report.Dataset.Name,
                original_file_name = report.Dataset.OriginalFileName,
                row_count = report.Dataset.RowCount,
                column_count = report.Dataset.ColumnCount,
                file_format = report.Dataset.FileFormat,
            };

        object? automlPayload = null;
        if (report.Experiment is not null)
        {
            var e = report.Experiment;
            automlPayload = new
            {
                thread_id = e.ThreadId,
                experiment_id = e.PythonExperimentId,
                run_id = e.PythonRunId,
                objective = e.Objective,
                task_type = e.TaskType,
                target_column = e.TargetColumn,
                primary_metric = e.PrimaryMetric,
                error_message = e.ErrorMessage,
                artifact_storage_key = e.ArtifactStorageKey,
                results = ParseJsonElementOrNull(e.ResultsJson),
                report = ParseJsonElementOrNull(e.ReportJson),
                logs = ParseJsonElementOrNull(e.LogsJson),
            };
        }

        object? chatbotPayload = null;
        if (report.AgentRun is not null)
        {
            var r = report.AgentRun;
            chatbotPayload = new
            {
                conversation_id = r.ConversationId,
                conversation_title = r.Conversation?.Title,
                user_query = r.UserQuery,
                assistant_response = r.FinalResponse,
                max_tool_calls = r.MaxToolCalls,
                tokens_used = r.TotalTokensUsed,
                error_message = r.ErrorMessage,
                tool_executions = r.ToolExecutions.Select(te => new
                {
                    tool_name = te.ToolName,
                    status = te.Status.ToString(),
                    duration_ms = te.DurationMs,
                    error_message = te.ErrorMessage,
                    input = ParseJsonElementOrNull(te.InputParameters),
                    output = ParseJsonElementOrNull(te.Output),
                }).ToList(),
            };
        }

        object? jobPayload = null;
        if (report.ProcessingJob is not null)
        {
            var j = report.ProcessingJob;
            jobPayload = new
            {
                job_type = j.JobType.ToString(),
                parameters = ParseJsonElementOrNull(j.Parameters),
                result = ParseJsonElementOrNull(j.Result),
                error_message = j.ErrorMessage,
            };
        }

        var execError = report.Experiment?.ErrorMessage ?? report.AgentRun?.ErrorMessage ?? report.ProcessingJob?.ErrorMessage;

        return new
        {
            report_name = report.ReportName,
            service_type = report.ServiceType,
            execution_id = report.ExecutionId,
            execution_status = report.ExecutionStatus,
            started_at = report.StartedAt?.ToUniversalTime().ToString("O"),
            completed_at = report.CompletedAt?.ToUniversalTime().ToString("O"),
            duration_ms = report.DurationMs,
            langfuse_trace_id = report.LangfuseTraceId,
            langfuse_session_id = report.LangfuseSessionId,
            execution_error = execError,
            dataset = datasetPayload,
            automl = automlPayload,
            chatbot = chatbotPayload,
            job = jobPayload,
        };
    }

    private static JsonElement? ParseJsonElementOrNull(string? raw)
    {
        if (string.IsNullOrWhiteSpace(raw)) return null;
        try
        {
            return JsonSerializer.Deserialize<JsonElement>(raw);
        }
        catch
        {
            return null;
        }
    }

    private static string Truncate(string val, int max) =>
        val.Length <= max ? val : val[..max];
}
