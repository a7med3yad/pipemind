using System.Net;
using System.Text;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.Logging.Abstractions;
using TheAnalyst.API.Configuration;
using TheAnalyst.API.Domain;
using TheAnalyst.API.Services;
using Xunit;

namespace TheAnalyst.API.Tests;

public class AnalyticsContractTests
{
    [Theory]
    [InlineData("{}")]
    [InlineData("{\"response\":12}")]
    [InlineData("{\"response\":\"\"}")]
    public void RejectsMalformedAiAnswer(string response)
    {
        Assert.Throws<InvalidDataException>(() => AiServiceClient.ReadAnswer(response));
    }

    [Fact]
    public void ReadsVerifiedAiAnswer()
    {
        Assert.Equal("Total: 55", AiServiceClient.ReadAnswer("{\"response\":\"Total: 55\"}"));
    }

    [Fact]
    public void ReportRendererPreservesMetricsAndEncodesText()
    {
        var report = new AnalystReport { Title = "Sales <review>", Metrics = "{\"revenue\":55,\"average\":11}" };
        var dataset = new Dataset { Name = "A & B", RowCount = 5, ColumnCount = 3 };
        var html = ReportService.BuildHtmlReport(report, dataset, "Verified total: 55");

        Assert.Contains("Sales &lt;review&gt;", html);
        Assert.Contains("A &amp; B", html);
        Assert.Contains("Rows: 5", html);
        Assert.Contains("&quot;revenue&quot;: 55", html);
        Assert.Contains("&quot;average&quot;: 11", html);
        Assert.Contains("Verified total: 55", html);
    }

    [Fact]
    public async Task ForecastPreservesUpstreamReadinessFailure()
    {
        using var http = new HttpClient(new ForecastHandler()) { BaseAddress = new Uri("http://offline.invalid") };
        var client = new AiServiceClient(http, NullLogger<AiServiceClient>.Instance);
        using var file = new MemoryStream(Encoding.UTF8.GetBytes("date,target\n2020-01-01,1"));
        var error = await Assert.ThrowsAsync<HttpRequestException>(
            () => client.ForecastAsync(file, "sales.csv", "{\"horizon_months\":6}", CancellationToken.None));
        Assert.Equal(HttpStatusCode.UnprocessableEntity, error.StatusCode);
    }

    private sealed class ForecastHandler : HttpMessageHandler
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal(HttpMethod.Post, request.Method);
            Assert.Equal("/api/v1/forecast", request.RequestUri!.AbsolutePath);
            var form = Assert.IsType<MultipartFormDataContent>(request.Content);
            Assert.Equal(2, form.Count());
            var parts = await form.ReadAsStringAsync(ct);
            Assert.Contains("sales.csv", parts);
            Assert.Contains("{\"horizon_months\":6}", parts);
            return new HttpResponseMessage(HttpStatusCode.UnprocessableEntity);
        }
    }

    [Fact]
    public async Task AutoMlClientCallsStartAndResumeWithExpectedPayloads()
    {
        var handler = new RecordingHandler();
        using var http = new HttpClient(handler) { BaseAddress = new Uri("http://ai-service.invalid") };
        var client = new AiServiceClient(http, NullLogger<AiServiceClient>.Instance);

        using var file = new MemoryStream(Encoding.UTF8.GetBytes("x,y\n1,0\n2,1"));
        var startResp = await client.StartAutoMlAsync(file, "data.csv", "exp-1", "thr-1", "Predict y", CancellationToken.None);
        Assert.Contains("AwaitingApproval", startResp);
        Assert.Equal("/api/v1/automl/experiments/start", handler.LastPath);

        var resumeResp = await client.ResumeAutoMlAsync("thr-1", "{\"decision\":{\"approved\":true}}", CancellationToken.None);
        Assert.Contains("Completed", resumeResp);
        Assert.Equal("/api/v1/automl/experiments/thr-1/resume", handler.LastPath);
    }

    [Fact]
    public void DatabaseOptionsBuildsVerifyFullRdsConnectionString()
    {
        var config = new Microsoft.Extensions.Configuration.ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["DB_HOST"] = "pipemind-postgres.ct8eyyya28mu.eu-north-1.rds.amazonaws.com",
                ["DB_PORT"] = "5432",
                ["DB_NAME"] = "pipemind",
                ["DB_USER"] = "pipemind_app",
                ["DB_PASSWORD"] = "secret-value",
                ["DB_SSLMODE"] = "VerifyFull",
                ["DB_SSLROOTCERT"] = "/etc/ssl/rds/global-bundle.pem",
                ["DB_POOL_SIZE"] = "5"
            })
            .Build();

        var conn = Configuration.DatabaseOptions.ResolveConnectionString(config);
        Assert.Contains("pipemind-postgres.ct8eyyya28mu.eu-north-1.rds.amazonaws.com", conn);
        Assert.Contains("Database=pipemind", conn);
        Assert.Contains("Username=pipemind_app", conn);
        Assert.Contains("SSL Mode=VerifyFull", conn, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("Max Pool Size=5", conn, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void S3SanitizeFileNameStripsPathTraversal()
    {
        Assert.Equal("passwd", S3FileStorageService.SanitizeFileName("../../etc/passwd"));
        Assert.Equal("sales_data.csv", S3FileStorageService.SanitizeFileName("C:\\temp\\sales data.csv"));
        Assert.Equal("file.bin", S3FileStorageService.SanitizeFileName("..."));
    }

    private sealed class RecordingHandler : HttpMessageHandler
    {
        public string? LastPath { get; private set; }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            LastPath = request.RequestUri!.AbsolutePath;
            var json = LastPath.EndsWith("/start", StringComparison.Ordinal)
                ? "{\"stage\":\"AwaitingApproval\",\"thread_id\":\"thr-1\"}"
                : "{\"stage\":\"Completed\",\"thread_id\":\"thr-1\"}";
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(json, Encoding.UTF8, "application/json")
            });
        }
    }
}
