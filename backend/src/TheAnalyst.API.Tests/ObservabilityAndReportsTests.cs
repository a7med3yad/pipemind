using System.Net;
using System.Security.Claims;
using System.Text;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging.Abstractions;
using Microsoft.Extensions.Options;
using TheAnalyst.API.Application.Abstraction;
using TheAnalyst.API.Common;
using TheAnalyst.API.Configuration;
using TheAnalyst.API.Controller;
using TheAnalyst.API.Data;
using TheAnalyst.API.Domain;
using TheAnalyst.API.Domain.Enums;
using TheAnalyst.API.Dtos;
using TheAnalyst.API.Services;
using Xunit;

namespace TheAnalyst.API.Tests;

public class ObservabilityAndReportsTests
{
    private static AppDbContext CreateUnusedDbContext() =>
        new(new DbContextOptionsBuilder<AppDbContext>()
            .UseNpgsql("Host=localhost;Database=unused_unit_test")
            .Options);

    private static PrometheusMonitoringService CreatePrometheusService(
        HttpMessageHandler handler,
        int cacheSeconds = 5,
        int timeoutSeconds = 2)
    {
        var http = new HttpClient(handler) { BaseAddress = new Uri("http://prometheus.invalid/prometheus/") };
        var cache = new MemoryCache(new MemoryCacheOptions());
        var opts = Options.Create(new PrometheusOptions
        {
            BaseUrl = "http://prometheus.invalid/prometheus",
            CacheSeconds = cacheSeconds,
            TimeoutSeconds = timeoutSeconds
        });
        var config = new ConfigurationBuilder().Build();
        var aiClient = new AiServiceClient(new HttpClient(new StubHandler()) { BaseAddress = new Uri("http://ai.invalid") },
            NullLogger<AiServiceClient>.Instance);
        return new PrometheusMonitoringService(
            http, cache, opts, CreateUnusedDbContext(), aiClient, config, NullLogger<PrometheusMonitoringService>.Instance);
    }

    [Fact]
    public async Task PrometheusAvailableReturnsRealMetricsTargetsAndAlertsWithoutFabrication()
    {
        var handler = new FakePrometheusHandler(healthy: true, targetDown: false, withAlert: true);
        var svc = CreatePrometheusService(handler);

        var res = await svc.GetInfrastructureAsync("15m", CancellationToken.None);

        Assert.True(res.PrometheusAvailable);
        Assert.Equal("connected", res.PrometheusStatus);
        Assert.Equal("15m", res.Range);
        Assert.Equal(8, res.Kpis.Count);
        Assert.True(res.TargetHealth.PrometheusServerAvailable);
        Assert.Equal(2, res.TargetHealth.TotalTargets);
        Assert.Equal(2, res.TargetHealth.HealthyTargets);
        Assert.Equal(0, res.TargetHealth.UnhealthyTargets);
        Assert.True(res.Alerts.AlertingConfigured);
        Assert.Single(res.Alerts.Alerts);
        Assert.Equal("HighApiErrorRate", res.Alerts.Alerts[0].Name);

        // Cached second call should not hit Prometheus HTTP handler again
        var countBefore = handler.CallCount;
        var res2 = await svc.GetInfrastructureAsync("15m", CancellationToken.None);
        Assert.Equal(countBefore, handler.CallCount);
        Assert.Equal(res.LastUpdatedUtc, res2.LastUpdatedUtc);
    }

    [Fact]
    public async Task PrometheusUnavailableAndTimeoutHandledCleanly()
    {
        var downSvc = CreatePrometheusService(new FakePrometheusHandler(healthy: false), cacheSeconds: 0);
        var down = await downSvc.GetInfrastructureAsync("5m", CancellationToken.None);

        Assert.False(down.PrometheusAvailable);
        Assert.Equal("unavailable", down.PrometheusStatus);
        Assert.False(down.TargetHealth.PrometheusServerAvailable);
        Assert.All(down.Kpis, k => Assert.False(k.Available));

        var timeoutSvc = CreatePrometheusService(new TimeoutHandler(), cacheSeconds: 0, timeoutSeconds: 1);
        var timedOut = await timeoutSvc.GetInfrastructureAsync("1h", CancellationToken.None);

        Assert.False(timedOut.PrometheusAvailable);
        Assert.Equal("timeout", timedOut.PrometheusStatus);
    }

    [Fact]
    public async Task UnhealthyScrapeTargetDistinguishedFromHealthyPrometheusServer()
    {
        var handler = new FakePrometheusHandler(healthy: true, targetDown: true, withAlert: false);
        var svc = CreatePrometheusService(handler, cacheSeconds: 0);

        var res = await svc.GetInfrastructureAsync("15m", CancellationToken.None);

        Assert.True(res.PrometheusAvailable);
        Assert.True(res.TargetHealth.PrometheusServerAvailable);
        Assert.Equal(2, res.TargetHealth.TotalTargets);
        Assert.Equal(1, res.TargetHealth.HealthyTargets);
        Assert.Equal(1, res.TargetHealth.UnhealthyTargets);
        Assert.Contains(res.TargetHealth.Targets, t => t.Health == "down" && t.LastError == "dial tcp 10.0.0.5:8001: connect: connection refused");
        Assert.False(res.Alerts.AlertingConfigured);
        Assert.Empty(res.Alerts.Alerts);
    }

    [Fact]
    public void PrometheusApiMetricsExportsValidExpositionFormat()
    {
        var metrics = new PrometheusApiMetrics();
        metrics.RequestStarted();
        metrics.RequestFinished("GET", "/api/v1/ml-reports", 200, 0.042);
        metrics.RequestFinished("POST", "/api/v1/experiments", 500, 0.310);
        metrics.RecordMlReportGenerated("AutoML", "ready");

        var text = metrics.RenderPrometheusText();
        Assert.Contains("pipemind_api_up 1", text);
        Assert.Contains("pipemind_api_http_requests_total{method=\"GET\",path=\"/api/v1/ml-reports\",status=\"2xx\"} 1", text);
        Assert.Contains("pipemind_api_http_requests_total{method=\"POST\",path=\"/api/v1/experiments\",status=\"5xx\"} 1", text);
        Assert.Contains("pipemind_ml_reports_generated_total{service=\"AutoML\",status=\"ready\"} 1", text);
    }

    [Fact]
    public void ApplyLiveSnapshotExtractsDeterministicLangfuseTraceIdAndSessionId()
    {
        var exp = new Experiment
        {
            Id = Guid.NewGuid(),
            Name = "Churn XGB",
            Objective = "Predict churn",
            ThreadId = "thr-churn99",
            PythonExperimentId = "exp-churn99",
            Status = ExperimentStatus.Executing
        };

        ExperimentService.ApplyLiveSnapshotInMemory(exp, """
        {
          "stage": "Completed",
          "experiment_id": "exp-churn99",
          "run_id": "run-11",
          "langfuse_trace_id": "0123456789abcdef0123456789abcdef",
          "langfuse_session_id": "thr-churn99"
        }
        """);

        Assert.Equal("0123456789abcdef0123456789abcdef", exp.LangfuseTraceId);
        Assert.Equal("thr-churn99", exp.LangfuseSessionId);
        Assert.Equal(ExperimentStatus.Completed, exp.Status);
    }

    [Fact]
    public async Task MlReportControllerEnforcesAuthorizationStreamingAndStateGuards()
    {
        var userA = Guid.NewGuid();
        var userB = Guid.NewGuid();
        var reportId = Guid.NewGuid();

        var stub = new StubMlReportService(ownerId: userA, reportId: reportId);
        var expStub = new StubExperimentService();
        var controller = new MlReportController(stub, expStub);

        // Unauthorized / different user gets 403 Forbid
        SetUser(controller, userB);
        Assert.IsType<ForbidResult>(await controller.Get(reportId, CancellationToken.None));
        Assert.IsType<ForbidResult>(await controller.Preview(reportId, CancellationToken.None));
        Assert.IsType<ForbidResult>(await controller.Download(reportId, "pdf", CancellationToken.None));
        Assert.IsType<ForbidResult>(await controller.Retry(reportId, CancellationToken.None));

        // Owner gets preview and streaming PDF download
        SetUser(controller, userA);
        var previewRes = Assert.IsType<OkObjectResult>(await controller.Preview(reportId, CancellationToken.None));
        var preview = Assert.IsType<MlExecutionReportPreviewResponse>(previewRes.Value);
        Assert.Equal("AutoML", preview.ServiceType);

        var dlRes = Assert.IsType<FileStreamResult>(await controller.Download(reportId, "pdf", CancellationToken.None));
        Assert.Equal("application/pdf", dlRes.ContentType);
        using var ms = new MemoryStream();
        await dlRes.FileStream.CopyToAsync(ms);
        Assert.StartsWith("%PDF-", Encoding.ASCII.GetString(ms.ToArray()));

        // Missing file in storage returns 404 NotFound
        stub.SimulateMissingFile = true;
        Assert.IsType<NotFoundObjectResult>(await controller.Download(reportId, "pdf", CancellationToken.None));
        stub.SimulateMissingFile = false;

        // Generating/failed report cannot be downloaded -> 409 Conflict
        stub.Status = MlExecutionReportStatus.Generating;
        Assert.IsType<ConflictObjectResult>(await controller.Download(reportId, "pdf", CancellationToken.None));

        // Running experiment cannot generate a final report -> 409 Conflict
        expStub.Status = ExperimentStatus.Executing;
        Assert.IsType<ConflictObjectResult>(await controller.EnsureForExperiment(Guid.NewGuid(), CancellationToken.None));
    }

    private static void SetUser(ControllerBase controller, Guid userId)
    {
        controller.ControllerContext = new ControllerContext
        {
            HttpContext = new DefaultHttpContext
            {
                User = new ClaimsPrincipal(new ClaimsIdentity(
                    [new Claim(ClaimTypes.NameIdentifier, userId.ToString())],
                    "TestJwt"))
            }
        };
    }

    private sealed class StubHandler : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct) =>
            Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{}", Encoding.UTF8, "application/json") });
    }

    private sealed class TimeoutHandler : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            await Task.Delay(TimeSpan.FromSeconds(5), ct);
            return new HttpResponseMessage(HttpStatusCode.OK);
        }
    }

    private sealed class FakePrometheusHandler(bool healthy, bool targetDown = false, bool withAlert = false) : HttpMessageHandler
    {
        public int CallCount { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            CallCount++;
            var path = request.RequestUri!.AbsolutePath;
            if (!healthy)
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.ServiceUnavailable));

            if (path.EndsWith("-/healthy", StringComparison.Ordinal))
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("Prometheus Server is Healthy.\n") });

            if (path.EndsWith("api/v1/targets", StringComparison.Ordinal))
            {
                var target2Health = targetDown ? "down" : "up";
                var target2Err = targetDown ? "dial tcp 10.0.0.5:8001: connect: connection refused" : "";
                var json = $$"""
                {
                  "status": "success",
                  "data": {
                    "activeTargets": [
                      {"labels":{"job":"pipemind-api","instance":"api:8080"},"health":"up","scrapeUrl":"http://api:8080/metrics","lastScrape":"2026-12-10T10:00:00Z","lastScrapeDuration":0.012,"lastError":"","scrapeInterval":"10s"},
                      {"labels":{"job":"pipemind","instance":"ai-service:8001"},"health":"{{target2Health}}","scrapeUrl":"http://ai-service:8001/metrics","lastScrape":"2026-12-10T10:00:00Z","lastScrapeDuration":0.015,"lastError":"{{target2Err}}","scrapeInterval":"10s"}
                    ]
                  }
                }
                """;
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") });
            }

            if (path.EndsWith("api/v1/rules", StringComparison.Ordinal))
            {
                var json = withAlert
                    ? """{"status":"success","data":{"groups":[{"name":"api","rules":[{"name":"HighApiErrorRate","type":"alerting"}]}]}}"""
                    : """{"status":"success","data":{"groups":[]}}""";
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") });
            }

            if (path.EndsWith("api/v1/alerts", StringComparison.Ordinal))
            {
                var json = withAlert
                    ? """{"status":"success","data":{"alerts":[{"labels":{"alertname":"HighApiErrorRate","severity":"critical","job":"pipemind-api"},"annotations":{"description":"5xx > 5%"},"state":"firing","activeAt":"2026-12-10T09:55:00Z"}]}}"""
                    : """{"status":"success","data":{"alerts":[]}}""";
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") });
            }

            if (path.EndsWith("api/v1/query_range", StringComparison.Ordinal))
            {
                var json = """
                {
                  "status":"success",
                  "data":{
                    "resultType":"matrix",
                    "result":[
                      {"metric":{"job":"pipemind-api","instance":"api:8080"},"values":[[1765360000,"12.5"],[1765360030,"14.2"]]}
                    ]
                  }
                }
                """;
                return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(json, Encoding.UTF8, "application/json") });
            }

            var vecJson = """
            {
              "status":"success",
              "data":{
                "resultType":"vector",
                "result":[{"metric":{"status":"2xx","job":"pipemind-api"},"value":[1765360030,"42"]}]
              }
            }
            """;
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(vecJson, Encoding.UTF8, "application/json") });
        }
    }

    private sealed class StubMlReportService(Guid ownerId, Guid reportId) : IMlReportService
    {
        public MlExecutionReportStatus Status { get; set; } = MlExecutionReportStatus.Ready;
        public bool SimulateMissingFile { get; set; }

        private MlExecutionReport BuildReport() => new()
        {
            Id = reportId,
            OwnerId = ownerId,
            ReportName = "Churn Baseline — AutoML Execution Report",
            ServiceType = "AutoML",
            ExecutionId = "exp-1",
            ExecutionStatus = "Completed",
            LangfuseTraceId = "0123456789abcdef0123456789abcdef",
            Status = Status,
            AvailableFormats = "pdf,markdown",
            GeneratedAt = DateTime.UtcNow
        };

        public Task<MlExecutionReport> EnqueueForExperimentAsync(Experiment experiment, CancellationToken ct = default) => Task.FromResult(BuildReport());
        public Task<MlExecutionReport> EnqueueForAgentRunAsync(AgentRun run, Guid ownerId1, Guid? datasetId, string? traceId, string? sessionId, string? modelName, string? conversationTitle, CancellationToken ct = default) => Task.FromResult(BuildReport());
        public Task<MlExecutionReport> EnqueueForProcessingJobAsync(ProcessingJob job, Guid ownerId1, string? datasetName, string? traceId = null, CancellationToken ct = default) => Task.FromResult(BuildReport());

        public Task<PagedResponse<MlExecutionReportSummaryDto>> ListAsync(Guid userId, string? search, string? serviceType, string? status, DateTime? fromUtc, DateTime? toUtc, int page, int pageSize, CancellationToken ct) =>
            Task.FromResult(new PagedResponse<MlExecutionReportSummaryDto> { Items = [MlReportService.MapSummary(BuildReport())], Page = page, PageSize = pageSize, TotalCount = 1 });

        public Task<(MlExecutionReport? Report, bool Forbidden)> GetAuthorizedAsync(Guid userId, Guid id, CancellationToken ct) =>
            Task.FromResult<(MlExecutionReport?, bool)>(id != reportId ? (null, false) : (userId != ownerId ? (null, true) : (BuildReport(), false)));

        public Task<(MlExecutionReport? Report, bool Forbidden, MlExecutionReportPreviewResponse? Preview)> GetPreviewAsync(Guid userId, Guid id, CancellationToken ct)
        {
            if (id != reportId) return Task.FromResult<(MlExecutionReport?, bool, MlExecutionReportPreviewResponse?)>((null, false, null));
            if (userId != ownerId) return Task.FromResult<(MlExecutionReport?, bool, MlExecutionReportPreviewResponse?)>((null, true, null));
            var r = BuildReport();
            return Task.FromResult<(MlExecutionReport?, bool, MlExecutionReportPreviewResponse?)>((r, false, new MlExecutionReportPreviewResponse(
                r.Id, r.ReportName, r.ServiceType, r.ExecutionId, r.ExecutionStatus, r.Status.ToString(),
                r.LangfuseTraceId, r.LangfuseSessionId, "available", r.GeneratedAt, ["pdf", "markdown"], null, new { ok = true }, "# Report")));
        }

        public Task<(Stream? Stream, string? ContentType, string? FileName, MlExecutionReport? Report, bool Forbidden, string? Error)> OpenDownloadStreamAsync(Guid userId, Guid id, string format, CancellationToken ct)
        {
            if (id != reportId) return Task.FromResult<(Stream?, string?, string?, MlExecutionReport?, bool, string?)>((null, null, null, null, false, "Not found"));
            if (userId != ownerId) return Task.FromResult<(Stream?, string?, string?, MlExecutionReport?, bool, string?)>((null, null, null, null, true, "Forbidden"));
            var r = BuildReport();
            if (Status != MlExecutionReportStatus.Ready)
                return Task.FromResult<(Stream?, string?, string?, MlExecutionReport?, bool, string?)>((null, null, null, r, false, "Not ready"));
            if (SimulateMissingFile)
                return Task.FromResult<(Stream?, string?, string?, MlExecutionReport?, bool, string?)>((null, null, null, r, false, "Missing file"));
            Stream s = new MemoryStream(Encoding.ASCII.GetBytes("%PDF-1.4\n%test\n"));
            return Task.FromResult<(Stream?, string?, string?, MlExecutionReport?, bool, string?)>((s, "application/pdf", "report.pdf", r, false, null));
        }

        public Task<(MlExecutionReport? Report, bool Forbidden)> RetryAsync(Guid userId, Guid id, CancellationToken ct) =>
            GetAuthorizedAsync(userId, id, ct);
    }

    private sealed class StubExperimentService : IExperimentService
    {
        public ExperimentStatus Status { get; set; } = ExperimentStatus.Completed;
        public Task<Experiment> CreateAndEnqueueAsync(Guid ownerId, Guid datasetId, string name, string objective, CancellationToken ct) => throw new NotImplementedException();
        public Task<(List<Experiment> Items, int TotalCount)> ListAsync(Guid ownerId, int page, int pageSize, CancellationToken ct) => throw new NotImplementedException();
        public Task<Experiment?> GetAsync(Guid ownerId, Guid experimentId, CancellationToken ct) => Task.FromResult<Experiment?>(new Experiment { Id = experimentId, OwnerId = ownerId, Status = Status });
        public Task<Experiment?> GetLiveAsync(Guid ownerId, Guid experimentId, CancellationToken ct) => throw new NotImplementedException();
        public Task<Experiment> SubmitApprovalAsync(Guid ownerId, Guid experimentId, bool approved, string? correction, List<string>? answers, CancellationToken ct) => throw new NotImplementedException();
        public Task<Experiment> EnqueueResumeAsync(Guid ownerId, Guid experimentId, object? decision, bool retryFailed, CancellationToken ct) => throw new NotImplementedException();
        public Task<Experiment> CancelAsync(Guid ownerId, Guid experimentId, CancellationToken ct) => throw new NotImplementedException();
        public Task<object?> GetLogsAsync(Guid ownerId, Guid experimentId, CancellationToken ct) => throw new NotImplementedException();
        public Task<(byte[] Bytes, string ContentType, string FileName)> DownloadReportAsync(Guid ownerId, Guid experimentId, string artifactKind, CancellationToken ct) => throw new NotImplementedException();
    }
}
