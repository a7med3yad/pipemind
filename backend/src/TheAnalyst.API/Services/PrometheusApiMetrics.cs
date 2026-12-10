using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.Text;

namespace TheAnalyst.API.Services;

/// <summary>
/// Zero-dependency Prometheus text-format metrics exporter for ASP.NET Core API.
/// Exposes HTTP request rates, status distribution, latency histograms, active requests,
/// process CPU/memory, and ML execution report counters at GET /metrics.
/// </summary>
public sealed class PrometheusApiMetrics
{
    private static readonly double[] LatencyBuckets = [0.005, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 15.0, 60.0];
    private static readonly long ProcessStartUnixSeconds = DateTimeOffset.UtcNow.ToUnixTimeSeconds();

    private long _activeRequests;
    private readonly ConcurrentDictionary<(string Method, string Route, string Status), long> _httpRequests = new();
    private readonly ConcurrentDictionary<(string Method, string Route), LatencyAccumulator> _httpDurations = new();
    private readonly ConcurrentDictionary<(string Service, string Status), long> _mlReports = new();

    public void RequestStarted() => Interlocked.Increment(ref _activeRequests);

    public void RequestFinished(string method, string route, int statusCode, double durationSeconds)
    {
        Interlocked.Decrement(ref _activeRequests);
        var m = string.IsNullOrWhiteSpace(method) ? "GET" : method.ToUpperInvariant();
        var r = string.IsNullOrWhiteSpace(route) ? "/" : route;
        var bucketStatus = $"{statusCode / 100}xx";

        _httpRequests.AddOrUpdate((m, r, bucketStatus), 1, (_, prev) => prev + 1);
        var acc = _httpDurations.GetOrAdd((m, r), _ => new LatencyAccumulator());
        acc.Observe(Math.Max(0.0, durationSeconds));
    }

    public void RecordMlReportGenerated(string serviceType, string status)
    {
        var svc = string.IsNullOrWhiteSpace(serviceType) ? "unknown" : serviceType;
        var st = string.IsNullOrWhiteSpace(status) ? "other" : status.ToLowerInvariant();
        _mlReports.AddOrUpdate((svc, st), 1, (_, prev) => prev + 1);
    }

    public string RenderPrometheusText()
    {
        var sb = new StringBuilder(4096);
        var proc = Process.GetCurrentProcess();
        var cpuSeconds = proc.TotalProcessorTime.TotalSeconds;
        var rssBytes = proc.WorkingSet64;
        var vmsBytes = proc.VirtualMemorySize64;
        var gcHeap = GC.GetTotalMemory(false);
        var threadCount = ThreadPool.ThreadCount;

        sb.AppendLine("# HELP pipemind_api_up 1 when the PipeMind ASP.NET Core API is healthy.");
        sb.AppendLine("# TYPE pipemind_api_up gauge");
        sb.AppendLine("pipemind_api_up 1");

        sb.AppendLine("# HELP pipemind_api_active_requests Currently in-flight HTTP requests.");
        sb.AppendLine("# TYPE pipemind_api_active_requests gauge");
        sb.AppendLine($"pipemind_api_active_requests {Math.Max(0, Interlocked.Read(ref _activeRequests))}");

        sb.AppendLine("# HELP pipemind_api_process_start_time_seconds Start time of the API process since unix epoch in seconds.");
        sb.AppendLine("# TYPE pipemind_api_process_start_time_seconds gauge");
        sb.AppendLine($"pipemind_api_process_start_time_seconds {ProcessStartUnixSeconds}");

        sb.AppendLine("# HELP pipemind_api_process_cpu_seconds_total Total user and system CPU time spent in seconds.");
        sb.AppendLine("# TYPE pipemind_api_process_cpu_seconds_total counter");
        sb.AppendLine($"pipemind_api_process_cpu_seconds_total {cpuSeconds.ToString("F4", CultureInfo.InvariantCulture)}");

        sb.AppendLine("# HELP pipemind_api_process_resident_memory_bytes Resident memory size in bytes.");
        sb.AppendLine("# TYPE pipemind_api_process_resident_memory_bytes gauge");
        sb.AppendLine($"pipemind_api_process_resident_memory_bytes {rssBytes}");

        sb.AppendLine("# HELP pipemind_api_process_virtual_memory_bytes Virtual memory size in bytes.");
        sb.AppendLine("# TYPE pipemind_api_process_virtual_memory_bytes gauge");
        sb.AppendLine($"pipemind_api_process_virtual_memory_bytes {vmsBytes}");

        sb.AppendLine("# HELP pipemind_api_gc_heap_bytes Managed GC heap size in bytes.");
        sb.AppendLine("# TYPE pipemind_api_gc_heap_bytes gauge");
        sb.AppendLine($"pipemind_api_gc_heap_bytes {gcHeap}");

        sb.AppendLine("# HELP pipemind_api_threadpool_threads Current .NET ThreadPool thread count.");
        sb.AppendLine("# TYPE pipemind_api_threadpool_threads gauge");
        sb.AppendLine($"pipemind_api_threadpool_threads {threadCount}");

        sb.AppendLine("# HELP pipemind_api_http_requests_total Total HTTP requests served by PipeMind ASP.NET Core API.");
        sb.AppendLine("# TYPE pipemind_api_http_requests_total counter");
        foreach (var kv in _httpRequests.OrderBy(k => k.Key.Route).ThenBy(k => k.Key.Status))
        {
            sb.AppendLine(
                $"pipemind_api_http_requests_total{{method=\"{EscapeLabel(kv.Key.Method)}\",path=\"{EscapeLabel(kv.Key.Route)}\",status=\"{EscapeLabel(kv.Key.Status)}\"}} {kv.Value}");
        }

        sb.AppendLine("# HELP pipemind_api_http_request_duration_seconds HTTP request duration histogram in seconds.");
        sb.AppendLine("# TYPE pipemind_api_http_request_duration_seconds histogram");
        foreach (var kv in _httpDurations.OrderBy(k => k.Key.Route))
        {
            var snap = kv.Value.Snapshot();
            var m = EscapeLabel(kv.Key.Method);
            var r = EscapeLabel(kv.Key.Route);
            for (var i = 0; i < LatencyBuckets.Length; i++)
            {
                var le = LatencyBuckets[i].ToString(CultureInfo.InvariantCulture);
                sb.AppendLine($"pipemind_api_http_request_duration_seconds_bucket{{method=\"{m}\",path=\"{r}\",le=\"{le}\"}} {snap.BucketCounts[i]}");
            }
            sb.AppendLine($"pipemind_api_http_request_duration_seconds_bucket{{method=\"{m}\",path=\"{r}\",le=\"+Inf\"}} {snap.Count}");
            sb.AppendLine($"pipemind_api_http_request_duration_seconds_sum{{method=\"{m}\",path=\"{r}\"}} {snap.Sum.ToString("F6", CultureInfo.InvariantCulture)}");
            sb.AppendLine($"pipemind_api_http_request_duration_seconds_count{{method=\"{m}\",path=\"{r}\"}} {snap.Count}");
        }

        sb.AppendLine("# HELP pipemind_ml_reports_generated_total Total ML execution reports processed.");
        sb.AppendLine("# TYPE pipemind_ml_reports_generated_total counter");
        foreach (var kv in _mlReports.OrderBy(k => k.Key.Service))
        {
            sb.AppendLine(
                $"pipemind_ml_reports_generated_total{{service=\"{EscapeLabel(kv.Key.Service)}\",status=\"{EscapeLabel(kv.Key.Status)}\"}} {kv.Value}");
        }

        return sb.ToString();
    }

    private static string EscapeLabel(string val) =>
        val.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\n", "\\n");

    private sealed class LatencyAccumulator
    {
        private readonly object _gate = new();
        private readonly long[] _buckets = new long[LatencyBuckets.Length];
        private long _count;
        private double _sum;

        public void Observe(double seconds)
        {
            lock (_gate)
            {
                _count++;
                _sum += seconds;
                for (var i = 0; i < LatencyBuckets.Length; i++)
                {
                    if (seconds <= LatencyBuckets[i])
                        _buckets[i]++;
                }
            }
        }

        public (long[] BucketCounts, long Count, double Sum) Snapshot()
        {
            lock (_gate)
            {
                return ((long[])_buckets.Clone(), _count, _sum);
            }
        }
    }
}

public sealed class PrometheusMetricsMiddleware
{
    private readonly RequestDelegate _next;
    private readonly PrometheusApiMetrics _metrics;

    public PrometheusMetricsMiddleware(RequestDelegate next, PrometheusApiMetrics metrics)
    {
        _next = next;
        _metrics = metrics;
    }

    public async Task InvokeAsync(HttpContext context)
    {
        if (context.Request.Path.Equals("/metrics", StringComparison.OrdinalIgnoreCase))
        {
            await _next(context);
            return;
        }

        _metrics.RequestStarted();
        var sw = Stopwatch.StartNew();
        try
        {
            await _next(context);
        }
        finally
        {
            sw.Stop();
            var endpoint = context.GetEndpoint() as RouteEndpoint;
            var route = endpoint?.RoutePattern.RawText;
            if (string.IsNullOrWhiteSpace(route))
                route = context.Request.Path.Value ?? "/";
            if (!route.StartsWith('/'))
                route = "/" + route;
            _metrics.RequestFinished(context.Request.Method, route, context.Response.StatusCode, sw.Elapsed.TotalSeconds);
        }
    }
}
