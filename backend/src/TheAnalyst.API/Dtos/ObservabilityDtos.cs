namespace TheAnalyst.API.Dtos;

// ──────────── Prometheus Infrastructure Monitoring DTOs ────────────

public record MetricPointDto(long TimestampUnix, double Value);

public record MetricSeriesDto(
    string Name,
    Dictionary<string, string> Labels,
    List<MetricPointDto> Points
);

public record InfrastructureKpiDto(
    string Id,
    string Label,
    bool Available,
    double? Value,
    string Unit,
    string FormattedValue,
    string Status, // healthy | warning | critical | unavailable
    string? ThresholdNote,
    List<MetricPointDto> Sparkline,
    string? UnavailableReason = null
);

public record InfrastructureSectionDto(
    string Id,
    string Title,
    bool Available,
    string? UnavailableReason,
    Dictionary<string, object?> Summary,
    List<MetricSeriesDto> Series
);

public record PrometheusTargetHealthDto(
    string Job,
    string Instance,
    string Health, // up | down | unknown
    string ScrapeUrl,
    DateTime? LastScrapeUtc,
    double LastScrapeDurationSeconds,
    string? LastError,
    string ScrapeInterval
);

public record PrometheusTargetSummaryDto(
    bool PrometheusServerAvailable,
    int TotalTargets,
    int HealthyTargets,
    int UnhealthyTargets,
    List<PrometheusTargetHealthDto> Targets
);

public record PrometheusAlertDto(
    string Name,
    string Severity,
    string State,
    string Service,
    DateTime? ActiveAtUtc,
    long? DurationSeconds,
    string Description
);

public record AlertsSummaryDto(
    bool AlertingConfigured,
    int AlertRulesCount,
    int ActiveAlertsCount,
    string? Notice,
    List<PrometheusAlertDto> Alerts
);

public record InfrastructureMonitoringResponse(
    string Range,
    DateTime LastUpdatedUtc,
    bool PrometheusAvailable,
    string PrometheusStatus, // connected | unavailable | timeout
    string? ErrorMessage,
    long QueryDurationMs,
    List<InfrastructureKpiDto> Kpis,
    InfrastructureSectionDto Cpu,
    InfrastructureSectionDto Memory,
    InfrastructureSectionDto Storage,
    InfrastructureSectionDto Network,
    InfrastructureSectionDto ApplicationAndContainers,
    PrometheusTargetSummaryDto TargetHealth,
    AlertsSummaryDto Alerts
);

// ──────────── Observability Overview & Service Health DTOs ────────────

public record ServiceHealthItemDto(
    string Id,
    string Name,
    string Category,
    string Status, // healthy | degraded | unavailable | not_configured
    string Summary,
    double? LatencyMs,
    double? ErrorRatePct,
    long? TotalExecutions24h,
    long? FailedExecutions24h,
    Dictionary<string, object?> Details
);

public record ServiceHealthResponse(
    DateTime CheckedAtUtc,
    string OverallStatus,
    List<ServiceHealthItemDto> Services
);

public record RecentExecutionSummaryDto(
    string ExecutionId,
    string ServiceType,
    string Name,
    string Status,
    string? LangfuseTraceId,
    DateTime? StartedAt,
    DateTime? CompletedAt,
    long? DurationMs,
    string? ErrorMessage
);

public record ObservabilityOverviewResponse(
    DateTime CheckedAtUtc,
    string OverallInfrastructureStatus,
    bool PrometheusHealthy,
    int HealthyTargets,
    int TotalTargets,
    int ActiveAlertsCount,
    bool AlertingConfigured,
    List<ServiceHealthItemDto> Services,
    List<RecentExecutionSummaryDto> RecentExecutions,
    List<RecentExecutionSummaryDto> FailedExecutions,
    List<MlExecutionReportSummaryDto> RecentReports,
    List<PrometheusAlertDto> ActiveAlerts
);

// ──────────── Langfuse ML Execution Reports DTOs ────────────

public record MlExecutionReportSummaryDto(
    Guid Id,
    string ReportName,
    string ServiceType,
    string ExecutionId,
    string ExecutionStatus,
    string? LangfuseTraceId,
    string? LangfuseSessionId,
    string? LangfuseTraceStatus,
    string Status, // Pending | Generating | Ready | Failed
    DateTime? GeneratedAt,
    List<string> AvailableFormats,
    long? DurationMs,
    Guid? DatasetId,
    string? ErrorMessage,
    DateTime CreatedAt
);

public record MlExecutionReportPreviewResponse(
    Guid Id,
    string ReportName,
    string ServiceType,
    string ExecutionId,
    string ExecutionStatus,
    string Status,
    string? LangfuseTraceId,
    string? LangfuseSessionId,
    string? LangfuseTraceStatus,
    DateTime? GeneratedAt,
    List<string> AvailableFormats,
    string? ErrorMessage,
    object? StructuredReport,
    string? MarkdownPreview
);
