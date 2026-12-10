using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using TheAnalyst.API.Application.Abstraction;

namespace TheAnalyst.API.Services;

public sealed class AiServiceClient : IAiServiceClient
{
    private readonly HttpClient _http;
    private readonly ILogger<AiServiceClient> _log;

    public AiServiceClient(HttpClient http, ILogger<AiServiceClient> log)
    {
        _http = http;
        _log = log;
    }

    public async Task<bool> IsReadyAsync(CancellationToken ct)
    {
        using var response = await _http.GetAsync("/health/ready", ct);
        return response.IsSuccessStatusCode;
    }

    // ── Profile ──
    public async Task<string> ProfileAsync(Stream file, string fileName, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        return await PostAndReadAsync("/api/v1/profile", form, ct);
    }

    // ── Quality ──
    public async Task<string> QualityAsync(Stream file, string fileName, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        return await PostAndReadAsync("/api/v1/quality", form, ct);
    }

    // ── Metrics ──
    public async Task<string> MetricsAsync(Stream file, string fileName, string requestJson, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        form.Add(new StringContent(requestJson, Encoding.UTF8, "application/json"), "request_str");
        return await PostAndReadAsync("/api/v1/metrics", form, ct);
    }

    // ── Anomalies ──
    public async Task<string> AnomaliesAsync(Stream file, string fileName, string requestJson, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        form.Add(new StringContent(requestJson, Encoding.UTF8, "application/json"), "request_str");
        return await PostAndReadAsync("/api/v1/anomalies", form, ct);
    }

    // ── Cleaning Preview ──
    public async Task<string> CleaningPreviewAsync(Stream file, string fileName, string operationsJson, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        form.Add(new StringContent(operationsJson, Encoding.UTF8, "application/json"), "request_str");
        return await PostAndReadAsync("/api/v1/cleaning/preview", form, ct);
    }

    // ── Cleaning Execute (Python returns the raw CSV file) ──
    public async Task<(byte[] FileBytes, string ResultJson)> CleaningExecuteAsync(Stream file, string fileName, string operationsJson, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        form.Add(new StringContent(operationsJson, Encoding.UTF8, "application/json"), "request_str");
        using var response = await _http.PostAsync("/api/v1/cleaning/execute", form, ct);

        if (!response.IsSuccessStatusCode)
        {
            _log.LogWarning("AI service cleaning/execute returned {Status}", (int)response.StatusCode);
            throw new HttpRequestException($"AI service returned {(int)response.StatusCode}.", null, response.StatusCode);
        }

        var fileBytes = await response.Content.ReadAsByteArrayAsync(ct);
        return (fileBytes, "{}");
    }

    // ── AI Analyze ──
    public async Task<string> AnalyzeAsync(string contextJson, CancellationToken ct)
    {
        using var content = new StringContent(contextJson, Encoding.UTF8, "application/json");
        return await PostAndReadAsync("/api/v1/ai/analyze", content, ct);
    }

    // ── AI Chat ──
    public async Task<string> ChatAsync(string messagesJson, CancellationToken ct)
    {
        using var content = new StringContent(messagesJson, Encoding.UTF8, "application/json");
        return await PostAndReadAsync("/api/v1/ai/chat", content, ct);
    }

    public async Task<string> ForecastAsync(Stream file, string fileName, string requestJson, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        form.Add(new StringContent(requestJson, Encoding.UTF8, "application/json"), "request_str");
        return await PostAndReadAsync("/api/v1/forecast", form, ct);
    }

    public async Task<byte[]> RenderReportPdfAsync(string html, CancellationToken ct)
    {
        using var content = new StringContent(JsonSerializer.Serialize(new { html }), Encoding.UTF8, "application/json");
        using var response = await _http.PostAsync("/api/v1/reports/pdf", content, ct);
        response.EnsureSuccessStatusCode();
        if (response.Content.Headers.ContentType?.MediaType != "application/pdf")
            throw new HttpRequestException("Report renderer returned an unexpected content type.");
        return await response.Content.ReadAsByteArrayAsync(ct);
    }

    // ── AutoML Workflow ──
    public async Task<string> StartAutoMlAsync(Stream file, string fileName, string experimentId, string threadId, string objective, CancellationToken ct)
    {
        using var form = BuildFileForm(file, fileName);
        form.Add(new StringContent(experimentId, Encoding.UTF8), "experiment_id");
        form.Add(new StringContent(threadId, Encoding.UTF8), "thread_id");
        form.Add(new StringContent(objective, Encoding.UTF8), "objective");
        return await PostAndReadAsync("/api/v1/automl/experiments/start", form, ct);
    }

    public async Task<string> ResumeAutoMlAsync(string threadId, string requestJson, CancellationToken ct)
    {
        using var content = new StringContent(requestJson, Encoding.UTF8, "application/json");
        return await PostAndReadAsync($"/api/v1/automl/experiments/{Uri.EscapeDataString(threadId)}/resume", content, ct);
    }

    public async Task<string> GetAutoMlStatusAsync(string threadId, CancellationToken ct) =>
        await GetAndReadAsync($"/api/v1/automl/experiments/{Uri.EscapeDataString(threadId)}/status", ct);

    public async Task<string> GetAutoMlLogsAsync(string threadId, CancellationToken ct) =>
        await GetAndReadAsync($"/api/v1/automl/experiments/{Uri.EscapeDataString(threadId)}/logs", ct);

    public async Task<(byte[] Bytes, string ContentType, string FileName)> DownloadAutoMlArtifactAsync(string threadId, string artifactKind, CancellationToken ct)
    {
        var url = $"/api/v1/automl/experiments/{Uri.EscapeDataString(threadId)}/artifacts/{Uri.EscapeDataString(artifactKind)}";
        using var response = await _http.GetAsync(url, ct);
        if (!response.IsSuccessStatusCode)
        {
            _log.LogWarning("AI service {Url} returned {Status}", url, (int)response.StatusCode);
            throw new HttpRequestException($"AI service returned {(int)response.StatusCode}.", null, response.StatusCode);
        }

        var bytes = await response.Content.ReadAsByteArrayAsync(ct);
        var contentType = response.Content.Headers.ContentType?.MediaType ?? "application/octet-stream";
        var fileName = response.Content.Headers.ContentDisposition?.FileName?.Trim('"')
            ?? $"{threadId}_{artifactKind}";
        return (bytes, contentType, fileName);
    }

    // ── Helpers ──
    internal static string ReadAnswer(string body)
    {
        using var document = JsonDocument.Parse(body);
        if (document.RootElement.ValueKind == JsonValueKind.Object &&
            document.RootElement.TryGetProperty("response", out var response) &&
            response.ValueKind == JsonValueKind.String &&
            response.GetString() is { Length: > 0 } answer)
        {
            return answer;
        }

        throw new InvalidDataException("AI service returned an invalid answer.");
    }

    private static MultipartFormDataContent BuildFileForm(Stream file, string fileName)
    {
        var form = new MultipartFormDataContent();
        var streamContent = new StreamContent(file);
        streamContent.Headers.ContentType = new MediaTypeHeaderValue("application/octet-stream");
        form.Add(streamContent, "file", Path.GetFileName(fileName));
        return form;
    }

    private async Task<string> GetAndReadAsync(string url, CancellationToken ct)
    {
        using var response = await _http.GetAsync(url, ct);
        if (!response.IsSuccessStatusCode)
        {
            _log.LogWarning("AI service {Url} returned {Status}", url, (int)response.StatusCode);
            throw new HttpRequestException($"AI service returned {(int)response.StatusCode}.", null, response.StatusCode);
        }
        return await response.Content.ReadAsStringAsync(ct);
    }

    private async Task<string> PostAndReadAsync(string url, HttpContent content, CancellationToken ct)
    {
        using var response = await _http.PostAsync(url, content, ct);
        if (!response.IsSuccessStatusCode)
        {
            _log.LogWarning("AI service {Url} returned {Status}", url, (int)response.StatusCode);
            throw new HttpRequestException($"AI service returned {(int)response.StatusCode}.", null, response.StatusCode);
        }
        return await response.Content.ReadAsStringAsync(ct);
    }
}
