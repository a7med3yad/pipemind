using TheAnalyst.API.Common;
using TheAnalyst.API.Domain;
using TheAnalyst.API.Dtos;

namespace TheAnalyst.API.Application.Abstraction;

public interface IPrometheusMonitoringService
{
    Task<InfrastructureMonitoringResponse> GetInfrastructureAsync(string range, CancellationToken ct);
    Task<ServiceHealthResponse> GetServiceHealthAsync(Guid userId, CancellationToken ct);
    Task<ObservabilityOverviewResponse> GetOverviewAsync(Guid userId, CancellationToken ct);
}

public interface IMlReportQueue
{
    ValueTask EnqueueAsync(Guid reportId, CancellationToken ct = default);
}

public interface IMlReportService
{
    Task<MlExecutionReport> EnqueueForExperimentAsync(Experiment experiment, CancellationToken ct = default);
    Task<MlExecutionReport> EnqueueForAgentRunAsync(
        AgentRun run,
        Guid ownerId,
        Guid? datasetId,
        string? traceId,
        string? sessionId,
        string? modelName,
        string? conversationTitle,
        CancellationToken ct = default);
    Task<MlExecutionReport> EnqueueForProcessingJobAsync(
        ProcessingJob job,
        Guid ownerId,
        string? datasetName,
        string? traceId = null,
        CancellationToken ct = default);

    Task<PagedResponse<MlExecutionReportSummaryDto>> ListAsync(
        Guid userId,
        string? search,
        string? serviceType,
        string? status,
        DateTime? fromUtc,
        DateTime? toUtc,
        int page,
        int pageSize,
        CancellationToken ct);

    Task<(MlExecutionReport? Report, bool Forbidden)> GetAuthorizedAsync(Guid userId, Guid reportId, CancellationToken ct);
    Task<(MlExecutionReport? Report, bool Forbidden, MlExecutionReportPreviewResponse? Preview)> GetPreviewAsync(Guid userId, Guid reportId, CancellationToken ct);
    Task<(Stream? Stream, string? ContentType, string? FileName, MlExecutionReport? Report, bool Forbidden, string? Error)> OpenDownloadStreamAsync(
        Guid userId, Guid reportId, string format, CancellationToken ct);
    Task<(MlExecutionReport? Report, bool Forbidden)> RetryAsync(Guid userId, Guid reportId, CancellationToken ct);
}
