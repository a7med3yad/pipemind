using TheAnalyst.API.Domain.Enums;

namespace TheAnalyst.API.Domain;

public class MlExecutionReport : BaseEntity
{
    public string ReportName { get; set; } = string.Empty;
    public string ServiceType { get; set; } = "AutoML"; // AutoML, Chatbot, Forecasting, AnomalyDetection, Analytics, Profiling, Cleaning
    public string ExecutionId { get; set; } = string.Empty;
    public string ExecutionStatus { get; set; } = "Completed";

    public Guid? ExperimentId { get; set; }
    public Experiment? Experiment { get; set; }

    public Guid? AgentRunId { get; set; }
    public AgentRun? AgentRun { get; set; }

    public Guid? ProcessingJobId { get; set; }
    public ProcessingJob? ProcessingJob { get; set; }

    public Guid? DatasetId { get; set; }
    public Dataset? Dataset { get; set; }

    public Guid OwnerId { get; set; }
    public ApplicationUser Owner { get; set; } = null!;

    public string? LangfuseTraceId { get; set; }
    public string? LangfuseSessionId { get; set; }
    public string? LangfuseTraceStatus { get; set; } // available | not_found | unavailable | not_configured

    public MlExecutionReportStatus Status { get; set; } = MlExecutionReportStatus.Pending;
    public string PrimaryFormat { get; set; } = "pdf";
    public string AvailableFormats { get; set; } = "pdf,markdown";

    public string? PdfStorageKey { get; set; }
    public string? MarkdownStorageKey { get; set; }
    public string? ReportPayloadJson { get; set; }
    public string? LangfuseSnapshotJson { get; set; }

    public DateTime? StartedAt { get; set; }
    public DateTime? CompletedAt { get; set; }
    public long? DurationMs { get; set; }
    public DateTime? GeneratedAt { get; set; }
    public string? ErrorMessage { get; set; }

    public bool PendingGeneration { get; set; }
    public int RetryCount { get; set; }
    public int MaxRetries { get; set; } = 3;
    public string? LeaseOwner { get; set; }
    public DateTime? LeaseExpiresAt { get; set; }
    public DateTime? NextRetryAt { get; set; }
}
