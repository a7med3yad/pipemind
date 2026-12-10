using System.Diagnostics;
using System.Globalization;
using System.Net.Http.Headers;
using System.Text;
using System.Text.Json;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Caching.Memory;
using Microsoft.Extensions.Options;
using TheAnalyst.API.Application.Abstraction;
using TheAnalyst.API.Configuration;
using TheAnalyst.API.Data;
using TheAnalyst.API.Domain.Enums;
using TheAnalyst.API.Dtos;

namespace TheAnalyst.API.Services;

public sealed class PrometheusMonitoringService : IPrometheusMonitoringService
{
    private readonly HttpClient _http;
    private readonly IMemoryCache _cache;
    private readonly PrometheusOptions _options;
    private readonly AppDbContext _db;
    private readonly IAiServiceClient _ai;
    private readonly IConfiguration _config;
    private readonly ILogger<PrometheusMonitoringService> _log;

    private static readonly Dictionary<string, (TimeSpan Window, string Step, string RateWindow)> RangeSpecs = new(StringComparer.OrdinalIgnoreCase)
    {
        ["5m"] = (TimeSpan.FromMinutes(5), "15s", "1m"),
        ["15m"] = (TimeSpan.FromMinutes(15), "30s", "2m"),
        ["30m"] = (TimeSpan.FromMinutes(30), "60s", "5m"),
        ["1h"] = (TimeSpan.FromHours(1), "120s", "5m"),
        ["6h"] = (TimeSpan.FromHours(6), "300s", "10m"),
        ["24h"] = (TimeSpan.FromHours(24), "600s", "15m"),
    };

    public PrometheusMonitoringService(
        HttpClient http,
        IMemoryCache cache,
        IOptions<PrometheusOptions> options,
        AppDbContext db,
        IAiServiceClient ai,
        IConfiguration config,
        ILogger<PrometheusMonitoringService> log)
    {
        _http = http;
        _cache = cache;
        _options = options.Value;
        _db = db;
        _ai = ai;
        _config = config;
        _log = log;

        if (!string.IsNullOrWhiteSpace(_options.Username) && !string.IsNullOrWhiteSpace(_options.Password))
        {
            var token = Convert.ToBase64String(Encoding.UTF8.GetBytes($"{_options.Username}:{_options.Password}"));
            _http.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Basic", token);
        }
    }

    public async Task<InfrastructureMonitoringResponse> GetInfrastructureAsync(string range, CancellationToken ct)
    {
        var normalizedRange = RangeSpecs.ContainsKey(range ?? string.Empty) ? range!.ToLowerInvariant() : "15m";
        var cacheKey = $"prom:infra:{normalizedRange}";

        if (_options.CacheSeconds > 0 && _cache.TryGetValue<InfrastructureMonitoringResponse>(cacheKey, out var cached) && cached is not null)
        {
            return cached;
        }

        var sw = Stopwatch.StartNew();
        var (window, step, rateWin) = RangeSpecs[normalizedRange];
        var nowUtc = DateTime.UtcNow;
        var endUnix = new DateTimeOffset(nowUtc).ToUnixTimeSeconds();
        var startUnix = new DateTimeOffset(nowUtc - window).ToUnixTimeSeconds();

        // 1. Check Prometheus server health separately from scrape target health
        var (promHealthy, promStatus, promError) = await CheckPrometheusServerAsync(ct);
        if (!promHealthy)
        {
            sw.Stop();
            var unavailable = BuildUnavailableInfrastructure(normalizedRange, nowUtc, promStatus, promError, sw.ElapsedMilliseconds);
            return unavailable;
        }

        // 2. Query targets & alerts in parallel with metric ranges
        var targetsTask = FetchTargetsAsync(ct);
        var alertsTask = FetchAlertsAsync(ct);

        // Host & container CPU
        var hostCpuRangeTask = QueryRangeAsync($"100 - (avg(rate(node_cpu_seconds_total{{mode=\"idle\"}}[{rateWin}])) * 100)", startUnix, endUnix, step, ct);
        var containerCpuRangeTask = QueryRangeAsync($"sum by (name) (rate(container_cpu_usage_seconds_total{{name!=\"\"}}[{rateWin}])) * 100", startUnix, endUnix, step, ct);
        var processCpuRangeTask = QueryRangeAsync($"(sum by (job, instance) (rate(process_cpu_seconds_total[{rateWin}])) * 100) or (sum by (job, instance) (rate(pipemind_api_process_cpu_seconds_total[{rateWin}])) * 100)", startUnix, endUnix, step, ct);
        var load1RangeTask = QueryRangeAsync("node_load1", startUnix, endUnix, step, ct);

        // Host, container & process Memory
        var hostMemPctRangeTask = QueryRangeAsync("100 * (1 - (sum(node_memory_MemAvailable_bytes) / sum(node_memory_MemTotal_bytes)))", startUnix, endUnix, step, ct);
        var hostMemUsedTask = QueryInstantAsync("sum(node_memory_MemTotal_bytes - node_memory_MemAvailable_bytes)", ct);
        var hostMemAvailTask = QueryInstantAsync("sum(node_memory_MemAvailable_bytes)", ct);
        var containerMemRangeTask = QueryRangeAsync("sum by (name) (container_memory_working_set_bytes{name!=\"\"})", startUnix, endUnix, step, ct);
        var processMemRangeTask = QueryRangeAsync("(sum by (job, instance) (process_resident_memory_bytes)) or (sum by (job, instance) (pipemind_api_process_resident_memory_bytes)) or (sum by (job, instance) (go_memstats_alloc_bytes))", startUnix, endUnix, step, ct);

        // Storage
        var diskPctRangeTask = QueryRangeAsync("100 * (1 - (sum(node_filesystem_avail_bytes{fstype!~\"tmpfs|overlay|squashfs\"}) / sum(node_filesystem_size_bytes{fstype!~\"tmpfs|overlay|squashfs\"})))", startUnix, endUnix, step, ct);
        var diskFreeTask = QueryInstantAsync("sum(node_filesystem_avail_bytes{fstype!~\"tmpfs|overlay|squashfs\"})", ct);
        var diskReadRangeTask = QueryRangeAsync($"sum(rate(node_disk_read_bytes_total[{rateWin}]))", startUnix, endUnix, step, ct);
        var diskWriteRangeTask = QueryRangeAsync($"sum(rate(node_disk_written_bytes_total[{rateWin}]))", startUnix, endUnix, step, ct);

        // Network
        var netRxRangeTask = QueryRangeAsync($"sum(rate(node_network_receive_bytes_total{{device!=\"lo\"}}[{rateWin}])) or sum(rate(container_network_receive_bytes_total[{rateWin}]))", startUnix, endUnix, step, ct);
        var netTxRangeTask = QueryRangeAsync($"sum(rate(node_network_transmit_bytes_total{{device!=\"lo\"}}[{rateWin}])) or sum(rate(container_network_transmit_bytes_total[{rateWin}]))", startUnix, endUnix, step, ct);
        var tcpEstabRangeTask = QueryRangeAsync("sum(node_netstat_Tcp_CurrEstab)", startUnix, endUnix, step, ct);
        var activeConnsRangeTask = QueryRangeAsync("(sum(pipemind_api_active_requests) or vector(0)) + (sum(pipemind_active_workflows) or vector(0))", startUnix, endUnix, step, ct);

        // Application & Containers
        var reqRateRangeTask = QueryRangeAsync($"(sum(rate(pipemind_http_requests_total[{rateWin}])) or vector(0)) + (sum(rate(pipemind_api_http_requests_total[{rateWin}])) or vector(0))", startUnix, endUnix, step, ct);
        var errRateRangeTask = QueryRangeAsync($"100 * ((sum(rate(pipemind_http_requests_total{{status=\"5xx\"}}[{rateWin}])) or vector(0)) + (sum(rate(pipemind_api_http_requests_total{{status=\"5xx\"}}[{rateWin}])) or vector(0))) / clamp_min((sum(rate(pipemind_http_requests_total[{rateWin}])) or vector(0)) + (sum(rate(pipemind_api_http_requests_total[{rateWin}])) or vector(0)), 1e-9)", startUnix, endUnix, step, ct);
        var p50LatencyRangeTask = QueryRangeAsync($"histogram_quantile(0.50, sum by (le) (rate(pipemind_api_http_request_duration_seconds_bucket[{rateWin}]) or rate(pipemind_http_request_duration_seconds_bucket[{rateWin}])))", startUnix, endUnix, step, ct);
        var p95LatencyRangeTask = QueryRangeAsync($"histogram_quantile(0.95, sum by (le) (rate(pipemind_api_http_request_duration_seconds_bucket[{rateWin}]) or rate(pipemind_http_request_duration_seconds_bucket[{rateWin}])))", startUnix, endUnix, step, ct);
        var p99LatencyRangeTask = QueryRangeAsync($"histogram_quantile(0.99, sum by (le) (rate(pipemind_api_http_request_duration_seconds_bucket[{rateWin}]) or rate(pipemind_http_request_duration_seconds_bucket[{rateWin}])))", startUnix, endUnix, step, ct);
        var httpDistTask = QueryInstantVectorAsyncDict($"sum by (status) (increase(pipemind_api_http_requests_total[{normalizedRange}])) or sum by (status) (increase(pipemind_http_requests_total[{normalizedRange}]))", "status", ct);
        var restartsTask = QueryInstantVectorAsyncDict("sum by (container) (kube_pod_container_status_restarts_total)", "container", ct);
        var uptimeTask = QueryInstantAsyncDict("max by (job, instance) (time() - (process_start_time_seconds or pipemind_api_process_start_time_seconds))", "job", "instance", ct);
        var targetUpRangeTask = QueryRangeAsync("100 * avg(up)", startUnix, endUnix, step, ct);
        var apiUpRangeTask = QueryRangeAsync("100 * avg(up{job=~\"pipemind|pipemind-api\"})", startUnix, endUnix, step, ct);
        var containerAvailRangeTask = QueryRangeAsync("100 * count(time() - container_last_seen{name!=\"\"} < 60) / clamp_min(count(container_last_seen{name!=\"\"}), 1)", startUnix, endUnix, step, ct);

        await Task.WhenAll(
            targetsTask, alertsTask,
            hostCpuRangeTask, containerCpuRangeTask, processCpuRangeTask, load1RangeTask,
            hostMemPctRangeTask, hostMemUsedTask, hostMemAvailTask, containerMemRangeTask, processMemRangeTask,
            diskPctRangeTask, diskFreeTask, diskReadRangeTask, diskWriteRangeTask,
            netRxRangeTask, netTxRangeTask, tcpEstabRangeTask, activeConnsRangeTask,
            reqRateRangeTask, errRateRangeTask, p50LatencyRangeTask, p95LatencyRangeTask, p99LatencyRangeTask,
            httpDistTask, restartsTask, uptimeTask, targetUpRangeTask, apiUpRangeTask, containerAvailRangeTask);

        var targets = await targetsTask;
        var alerts = await alertsTask;

        var hostCpuSeries = await hostCpuRangeTask;
        var containerCpuSeries = await containerCpuRangeTask;
        var processCpuSeries = await processCpuRangeTask;
        var load1Series = await load1RangeTask;

        var hostMemPctSeries = await hostMemPctRangeTask;
        var hostMemUsed = await hostMemUsedTask;
        var hostMemAvail = await hostMemAvailTask;
        var containerMemSeries = await containerMemRangeTask;
        var processMemSeries = await processMemRangeTask;

        var diskPctSeries = await diskPctRangeTask;
        var diskFree = await diskFreeTask;
        var diskReadSeries = await diskReadRangeTask;
        var diskWriteSeries = await diskWriteRangeTask;

        var netRxSeries = await netRxRangeTask;
        var netTxSeries = await netTxRangeTask;
        var tcpEstabSeries = await tcpEstabRangeTask;
        var activeConnsSeries = await activeConnsRangeTask;

        var reqRateSeries = await reqRateRangeTask;
        var errRateSeries = await errRateRangeTask;
        var p50Series = await p50LatencyRangeTask;
        var p95Series = await p95LatencyRangeTask;
        var p99Series = await p99LatencyRangeTask;
        var httpDist = await httpDistTask;
        var restarts = await restartsTask;
        var uptimes = await uptimeTask;
        var targetUpSeries = await targetUpRangeTask;
        var apiUpSeries = await apiUpRangeTask;
        var containerAvailSeries = await containerAvailRangeTask;

        // Build 8 KPIs strictly from real Prometheus results
        var cpuSeriesForKpi = hostCpuSeries.Count > 0 ? hostCpuSeries : (containerCpuSeries.Count > 0 ? containerCpuSeries : processCpuSeries);
        var cpuLatest = LatestTotalOrAvg(cpuSeriesForKpi, average: hostCpuSeries.Count > 0);
        var cpuAvailable = cpuLatest.HasValue;

        var memHasHost = hostMemPctSeries.Count > 0;
        var memLatestPct = LatestValue(hostMemPctSeries);
        var totalProcessMemBytes = SumLatest(containerMemSeries.Count > 0 ? containerMemSeries : processMemSeries);

        var diskLatestPct = LatestValue(diskPctSeries);
        var netRxLatest = LatestValue(netRxSeries);
        var netTxLatest = LatestValue(netTxSeries);
        var netTotalBytesPerSec = (netRxLatest.HasValue || netTxLatest.HasValue)
            ? (netRxLatest ?? 0) + (netTxLatest ?? 0)
            : (double?)null;

        var containerAvailLatest = LatestValue(containerAvailSeries);
        var targetAvailPct = targets.TotalTargets > 0
            ? (double?)Math.Round(100.0 * targets.HealthyTargets / targets.TotalTargets, 1)
            : LatestValue(targetUpSeries);
        var apiAvailLatest = LatestValue(apiUpSeries);
        var reqRateLatest = LatestValue(reqRateSeries);
        var errRateLatest = LatestValue(errRateSeries);

        var kpis = new List<InfrastructureKpiDto>
        {
            new(
                "cpu_utilization",
                hostCpuSeries.Count > 0 ? "CPU Utilization" : "Process CPU Usage",
                cpuAvailable,
                cpuLatest.HasValue ? Math.Round(cpuLatest.Value, 2) : null,
                "%",
                cpuLatest.HasValue ? $"{cpuLatest.Value:F1}%" : "Unavailable",
                !cpuAvailable ? "unavailable" : (cpuLatest >= 90 ? "critical" : (cpuLatest >= 75 ? "warning" : "healthy")),
                "Warn >= 75% · Crit >= 90%",
                AggregateSparkline(cpuSeriesForKpi, average: hostCpuSeries.Count > 0),
                cpuAvailable ? null : "No CPU metrics scraped yet (requires node_exporter, cAdvisor, or process metrics)"),

            new(
                "memory_utilization",
                memHasHost ? "Memory Utilization" : "Process Memory RSS",
                memHasHost || totalProcessMemBytes.HasValue,
                memHasHost ? Math.Round(memLatestPct!.Value, 2) : (totalProcessMemBytes.HasValue ? Math.Round(totalProcessMemBytes.Value / (1024.0 * 1024.0), 1) : null),
                memHasHost ? "%" : "MB",
                memHasHost ? $"{memLatestPct!.Value:F1}%" : (totalProcessMemBytes.HasValue ? FormatBytes(totalProcessMemBytes.Value) : "Unavailable"),
                !memHasHost && !totalProcessMemBytes.HasValue
                    ? "unavailable"
                    : (memHasHost ? (memLatestPct >= 90 ? "critical" : (memLatestPct >= 80 ? "warning" : "healthy")) : "healthy"),
                memHasHost ? "Warn >= 80% · Crit >= 90%" : "Host % requires node_exporter",
                memHasHost
                    ? AggregateSparkline(hostMemPctSeries, average: true)
                    : AggregateSparkline(containerMemSeries.Count > 0 ? containerMemSeries : processMemSeries, average: false, scale: 1.0 / (1024.0 * 1024.0)),
                memHasHost || totalProcessMemBytes.HasValue ? null : "No memory metrics scraped"),

            new(
                "disk_usage",
                "Disk Usage",
                diskLatestPct.HasValue,
                diskLatestPct.HasValue ? Math.Round(diskLatestPct.Value, 2) : null,
                "%",
                diskLatestPct.HasValue ? $"{diskLatestPct.Value:F1}%" : "Unavailable",
                !diskLatestPct.HasValue ? "unavailable" : (diskLatestPct >= 90 ? "critical" : (diskLatestPct >= 80 ? "warning" : "healthy")),
                "Warn >= 80% · Crit >= 90%",
                AggregateSparkline(diskPctSeries, average: true),
                diskLatestPct.HasValue ? null : "Host filesystem metrics require node_exporter"),

            new(
                "network_throughput",
                "Network Throughput",
                netTotalBytesPerSec.HasValue,
                netTotalBytesPerSec.HasValue ? Math.Round(netTotalBytesPerSec.Value / 1024.0, 2) : null,
                "KB/s",
                netTotalBytesPerSec.HasValue ? $"{FormatBytes(netTotalBytesPerSec.Value)}/s" : "Unavailable",
                netTotalBytesPerSec.HasValue ? "healthy" : "unavailable",
                "RX + TX rate",
                CombineSparklines(netRxSeries, netTxSeries, scale: 1.0 / 1024.0),
                netTotalBytesPerSec.HasValue ? null : "Network interface metrics require node_exporter or cAdvisor"),

            new(
                "container_availability",
                containerAvailLatest.HasValue ? "Container Availability" : "Scrape Target Availability",
                containerAvailLatest.HasValue || targetAvailPct.HasValue,
                containerAvailLatest ?? targetAvailPct,
                "%",
                (containerAvailLatest ?? targetAvailPct) is double ca ? $"{ca:F1}%" : "Unavailable",
                (containerAvailLatest ?? targetAvailPct) is double cav
                    ? (cav < 80 ? "critical" : (cav < 100 ? "warning" : "healthy"))
                    : "unavailable",
                "Healthy = 100%",
                AggregateSparkline(containerAvailSeries.Count > 0 ? containerAvailSeries : targetUpSeries, average: true),
                null),

            new(
                "api_availability",
                "API Availability",
                apiAvailLatest.HasValue,
                apiAvailLatest.HasValue ? Math.Round(apiAvailLatest.Value, 1) : null,
                "%",
                apiAvailLatest.HasValue ? $"{apiAvailLatest.Value:F1}%" : "Unavailable",
                !apiAvailLatest.HasValue ? "unavailable" : (apiAvailLatest < 50 ? "critical" : (apiAvailLatest < 100 ? "warning" : "healthy")),
                "up{job=~\"pipemind|pipemind-api\"}",
                AggregateSparkline(apiUpSeries, average: true),
                apiAvailLatest.HasValue ? null : "API scrape targets not found in Prometheus"),

            new(
                "request_rate",
                "Request Rate",
                reqRateLatest.HasValue,
                reqRateLatest.HasValue ? Math.Round(reqRateLatest.Value, 3) : null,
                "req/s",
                reqRateLatest.HasValue ? $"{reqRateLatest.Value:F2} req/s" : "Unavailable",
                reqRateLatest.HasValue ? "healthy" : "unavailable",
                "Combined API + AI service",
                AggregateSparkline(reqRateSeries, average: false),
                reqRateLatest.HasValue ? null : "No HTTP request rate samples recorded yet"),

            new(
                "error_rate",
                "HTTP 5xx Error Rate",
                errRateLatest.HasValue,
                errRateLatest.HasValue ? Math.Round(errRateLatest.Value, 2) : null,
                "%",
                errRateLatest.HasValue ? $"{errRateLatest.Value:F2}%" : "Unavailable",
                !errRateLatest.HasValue ? "unavailable" : (errRateLatest >= 5 ? "critical" : (errRateLatest >= 1 ? "warning" : "healthy")),
                "Warn >= 1% · Crit >= 5%",
                AggregateSparkline(errRateSeries, average: false),
                errRateLatest.HasValue ? null : "No HTTP request rate samples recorded yet"),
        };

        // Detailed sections
        var cpuSeriesAll = new List<MetricSeriesDto>();
        cpuSeriesAll.AddRange(LabelSeries(hostCpuSeries, "Host CPU %"));
        cpuSeriesAll.AddRange(LabelSeries(containerCpuSeries, "Container CPU %", "name"));
        cpuSeriesAll.AddRange(LabelSeries(processCpuSeries, "Service CPU %", "job", "instance"));
        cpuSeriesAll.AddRange(LabelSeries(load1Series, "Load Avg (1m)"));

        var cpuSection = new InfrastructureSectionDto(
            "cpu",
            "CPU & Compute Saturation",
            cpuSeriesAll.Count > 0,
            cpuSeriesAll.Count > 0 ? null : "No CPU or saturation series returned by Prometheus.",
            new Dictionary<string, object?>
            {
                ["hostCpuPct"] = LatestValue(hostCpuSeries),
                ["load1m"] = LatestValue(load1Series),
                ["serviceSeriesCount"] = processCpuSeries.Count + containerCpuSeries.Count,
            },
            cpuSeriesAll);

        var memSeriesAll = new List<MetricSeriesDto>();
        memSeriesAll.AddRange(LabelSeries(hostMemPctSeries, "Host Memory %"));
        memSeriesAll.AddRange(ScaleSeries(LabelSeries(containerMemSeries, "Container Memory (MB)", "name"), 1.0 / (1024.0 * 1024.0)));
        memSeriesAll.AddRange(ScaleSeries(LabelSeries(processMemSeries, "Service RSS (MB)", "job", "instance"), 1.0 / (1024.0 * 1024.0)));

        var memSection = new InfrastructureSectionDto(
            "memory",
            "Memory Utilization",
            memSeriesAll.Count > 0,
            memSeriesAll.Count > 0 ? null : "No memory series returned by Prometheus.",
            new Dictionary<string, object?>
            {
                ["hostUtilizationPct"] = memLatestPct,
                ["usedBytes"] = hostMemUsed,
                ["availableBytes"] = hostMemAvail,
                ["processTotalBytes"] = totalProcessMemBytes,
            },
            memSeriesAll);

        var storageSeriesAll = new List<MetricSeriesDto>();
        storageSeriesAll.AddRange(LabelSeries(diskPctSeries, "Filesystem Used %"));
        storageSeriesAll.AddRange(ScaleSeries(LabelSeries(diskReadSeries, "Disk Read (KB/s)"), 1.0 / 1024.0));
        storageSeriesAll.AddRange(ScaleSeries(LabelSeries(diskWriteSeries, "Disk Write (KB/s)"), 1.0 / 1024.0));

        var storageSection = new InfrastructureSectionDto(
            "storage",
            "Storage & Disk I/O",
            storageSeriesAll.Count > 0 || diskFree.HasValue,
            storageSeriesAll.Count > 0 || diskFree.HasValue ? null : "Host storage & disk I/O metrics require node_exporter.",
            new Dictionary<string, object?>
            {
                ["filesystemUtilizationPct"] = diskLatestPct,
                ["freeBytes"] = diskFree,
                ["readBytesPerSec"] = LatestValue(diskReadSeries),
                ["writeBytesPerSec"] = LatestValue(diskWriteSeries),
            },
            storageSeriesAll);

        var netSeriesAll = new List<MetricSeriesDto>();
        netSeriesAll.AddRange(ScaleSeries(LabelSeries(netRxSeries, "Incoming Traffic (KB/s)"), 1.0 / 1024.0));
        netSeriesAll.AddRange(ScaleSeries(LabelSeries(netTxSeries, "Outgoing Traffic (KB/s)"), 1.0 / 1024.0));
        netSeriesAll.AddRange(LabelSeries(tcpEstabSeries, "TCP Established"));
        netSeriesAll.AddRange(LabelSeries(activeConnsSeries, "Active Requests & Workflows"));

        var networkSection = new InfrastructureSectionDto(
            "network",
            "Network & Connections",
            netSeriesAll.Count > 0,
            netSeriesAll.Count > 0 ? null : "Network interface metrics require node_exporter or cAdvisor.",
            new Dictionary<string, object?>
            {
                ["incomingBytesPerSec"] = netRxLatest,
                ["outgoingBytesPerSec"] = netTxLatest,
                ["tcpEstablished"] = LatestValue(tcpEstabSeries),
                ["activeRequestsAndWorkflows"] = LatestValue(activeConnsSeries),
            },
            netSeriesAll);

        var appSeriesAll = new List<MetricSeriesDto>();
        appSeriesAll.AddRange(LabelSeries(reqRateSeries, "Request Rate (req/s)"));
        appSeriesAll.AddRange(ScaleSeries(LabelSeries(p50Series, "Latency p50 (ms)"), 1000.0));
        appSeriesAll.AddRange(ScaleSeries(LabelSeries(p95Series, "Latency p95 (ms)"), 1000.0));
        appSeriesAll.AddRange(ScaleSeries(LabelSeries(p99Series, "Latency p99 (ms)"), 1000.0));

        var appSection = new InfrastructureSectionDto(
            "application",
            "Application & Containers",
            appSeriesAll.Count > 0 || uptimes.Count > 0 || targets.Targets.Count > 0,
            null,
            new Dictionary<string, object?>
            {
                ["requestRatePerSec"] = reqRateLatest,
                ["errorRatePct"] = errRateLatest,
                ["latencyP50Ms"] = LatestValue(p50Series) is double p50 ? Math.Round(p50 * 1000, 2) : null,
                ["latencyP95Ms"] = LatestValue(p95Series) is double p95 ? Math.Round(p95 * 1000, 2) : null,
                ["latencyP99Ms"] = LatestValue(p99Series) is double p99 ? Math.Round(p99 * 1000, 2) : null,
                ["httpStatusDistribution"] = httpDist,
                ["restarts"] = restarts,
                ["uptimesSeconds"] = uptimes,
            },
            appSeriesAll);

        sw.Stop();
        var response = new InfrastructureMonitoringResponse(
            normalizedRange,
            nowUtc,
            true,
            "connected",
            null,
            sw.ElapsedMilliseconds,
            kpis,
            cpuSection,
            memSection,
            storageSection,
            networkSection,
            appSection,
            targets,
            alerts);

        if (_options.CacheSeconds > 0)
        {
            _cache.Set(cacheKey, response, TimeSpan.FromSeconds(_options.CacheSeconds));
        }

        return response;
    }

    public async Task<ServiceHealthResponse> GetServiceHealthAsync(Guid userId, CancellationToken ct)
    {
        var checkedAt = DateTime.UtcNow;
        var since24h = checkedAt.AddHours(-24);
        var services = new List<ServiceHealthItemDto>();

        // 1. ASP.NET Core Gateway & PostgreSQL
        var dbHealthy = true;
        try
        {
            await _db.Database.CanConnectAsync(ct);
        }
        catch
        {
            dbHealthy = false;
        }
        services.Add(new ServiceHealthItemDto(
            "api-gateway",
            "ASP.NET Core API Gateway",
            "Core Platform",
            dbHealthy ? "healthy" : "degraded",
            dbHealthy ? "API gateway & PostgreSQL database operational." : "PostgreSQL connectivity degraded.",
            null,
            null,
            null,
            null,
            new Dictionary<string, object?> { ["databaseConnected"] = dbHealthy }));

        // 2. Python AI & AutoML Engine
        var aiHealthy = false;
        var automlConfigured = false;
        var e2bConfigured = false;
        var llmConfigured = false;
        var aiSw = Stopwatch.StartNew();
        try
        {
            var capsJson = await _ai.GetCapabilitiesAsync(ct);
            aiSw.Stop();
            aiHealthy = true;
            using var doc = JsonDocument.Parse(capsJson);
            if (doc.RootElement.TryGetProperty("runtime_availability", out var ra))
            {
                automlConfigured = ra.TryGetProperty("automl_configured", out var a) && a.GetBoolean();
                e2bConfigured = ra.TryGetProperty("e2b_configured", out var e) && e.GetBoolean();
                llmConfigured = ra.TryGetProperty("llm_configured", out var l) && l.GetBoolean();
            }
        }
        catch (Exception ex)
        {
            aiSw.Stop();
            _log.LogWarning(ex, "AI service capabilities probe failed during Service Health check");
        }

        services.Add(new ServiceHealthItemDto(
            "ai-service",
            "Python AI & Analytics Service",
            "Inference & Analytics",
            aiHealthy ? "healthy" : "unavailable",
            aiHealthy ? "FastAPI analytics & AutoML worker reachable." : "Python AI service unreachable.",
            aiSw.ElapsedMilliseconds,
            null,
            null,
            null,
            new Dictionary<string, object?>
            {
                ["automlConfigured"] = automlConfigured,
                ["e2bConfigured"] = e2bConfigured,
                ["llmConfigured"] = llmConfigured,
            }));

        // 3. AutoML Service executions (24h)
        var expStats = await _db.Experiments.AsNoTracking()
            .Where(e => e.OwnerId == userId && e.CreatedAt >= since24h)
            .GroupBy(e => e.Status)
            .Select(g => new { Status = g.Key, Count = g.Count() })
            .ToListAsync(ct);
        var expTotal = expStats.Sum(x => x.Count);
        var expFailed = expStats.Where(x => x.Status == ExperimentStatus.Failed).Sum(x => x.Count);
        var expActive = await _db.Experiments.AsNoTracking()
            .CountAsync(e => e.OwnerId == userId &&
                             e.Status != ExperimentStatus.Completed &&
                             e.Status != ExperimentStatus.Failed &&
                             e.Status != ExperimentStatus.Cancelled, ct);

        services.Add(new ServiceHealthItemDto(
            "automl",
            "AutoML Orchestrator (LangGraph + E2B)",
            "ML Service",
            !aiHealthy ? "unavailable" : (automlConfigured ? "healthy" : "degraded"),
            !aiHealthy ? "Upstream AI service offline." : (automlConfigured ? $"{expActive} active run(s)." : "AutoML LLM/E2B configuration incomplete."),
            null,
            expTotal > 0 ? Math.Round(100.0 * expFailed / expTotal, 1) : 0.0,
            expTotal,
            expFailed,
            new Dictionary<string, object?> { ["activeExperiments"] = expActive }));

        // 4. Chatbot / AI Copilot Service (24h)
        var agentRuns = await _db.AgentRuns.AsNoTracking()
            .Include(r => r.Conversation)
            .Where(r => r.Conversation.UserId == userId && r.CreatedAt >= since24h)
            .Select(r => new { r.Status, r.StartedAt, r.CompletedAt })
            .ToListAsync(ct);
        var chatTotal = agentRuns.Count;
        var chatFailed = agentRuns.Count(r => r.Status == AgentRunStatus.Failed);
        var chatAvgLat = agentRuns
            .Where(r => r.StartedAt.HasValue && r.CompletedAt.HasValue)
            .Select(r => (r.CompletedAt!.Value - r.StartedAt!.Value).TotalMilliseconds)
            .DefaultIfEmpty()
            .Average();

        services.Add(new ServiceHealthItemDto(
            "chatbot",
            "AI Copilot & Agent Service",
            "ML Service",
            !aiHealthy ? "unavailable" : (llmConfigured ? "healthy" : "degraded"),
            !aiHealthy ? "AI backend offline." : (llmConfigured ? "Conversational & analytical Q&A active." : "LLM provider key missing; deterministic fallback active."),
            chatAvgLat > 0 ? Math.Round(chatAvgLat, 1) : null,
            chatTotal > 0 ? Math.Round(100.0 * chatFailed / chatTotal, 1) : 0.0,
            chatTotal,
            chatFailed,
            new Dictionary<string, object?> { ["llmConfigured"] = llmConfigured }));

        // 5. Data Processing & Forecasting Jobs
        var jobs24h = await _db.ProcessingJobs.AsNoTracking()
            .Include(j => j.Dataset)
            .Where(j => j.Dataset.OwnerId == userId && j.CreatedAt >= since24h)
            .Select(j => new { j.Status })
            .ToListAsync(ct);
        var jobTotal = jobs24h.Count;
        var jobFailed = jobs24h.Count(j => j.Status == ProcessingJobStatus.Failed);

        services.Add(new ServiceHealthItemDto(
            "data-pipelines",
            "Profiling, Cleaning & Forecasting Pipelines",
            "Analytics Engine",
            aiHealthy ? "healthy" : "unavailable",
            aiHealthy ? "Tabular analytics pipelines ready." : "Python analytics engine unreachable.",
            null,
            jobTotal > 0 ? Math.Round(100.0 * jobFailed / jobTotal, 1) : 0.0,
            jobTotal,
            jobFailed,
            new Dictionary<string, object?>()));

        // 6. Langfuse Tracing Service
        var lfStatus = "not_configured";
        var lfMsg = "Langfuse probe unavailable.";
        string? lfBaseUrl = null;
        try
        {
            var lfJson = await _ai.GetLangfuseStatusAsync(ct);
            using var lfDoc = JsonDocument.Parse(lfJson);
            lfStatus = lfDoc.RootElement.TryGetProperty("status", out var st) ? st.GetString() ?? "unavailable" : "unavailable";
            lfMsg = lfDoc.RootElement.TryGetProperty("error", out var er) && er.ValueKind == JsonValueKind.String
                ? er.GetString()!
                : (lfStatus == "healthy" ? "Connected to Langfuse tracing." : "Langfuse not configured.");
            lfBaseUrl = lfDoc.RootElement.TryGetProperty("base_url", out var bu) ? bu.GetString() : null;
        }
        catch (Exception ex)
        {
            lfStatus = "unavailable";
            lfMsg = $"Could not reach AI service for Langfuse status: {ex.Message}";
        }

        services.Add(new ServiceHealthItemDto(
            "langfuse",
            "Langfuse LLM Observability",
            "Observability",
            lfStatus,
            lfMsg,
            null,
            null,
            null,
            null,
            new Dictionary<string, object?> { ["baseUrl"] = lfBaseUrl }));

        // 7. Prometheus Monitoring Server
        var (promOk, promState, promErr) = await CheckPrometheusServerAsync(ct);
        services.Add(new ServiceHealthItemDto(
            "prometheus",
            "Prometheus Metrics Server",
            "Observability",
            promOk ? "healthy" : "unavailable",
            promOk ? "Prometheus TSDB healthy and queryable." : (promErr ?? $"Prometheus {promState}."),
            null,
            null,
            null,
            null,
            new Dictionary<string, object?> { ["status"] = promState }));

        var overall = services.Any(s => s.Status == "unavailable" && s.Id is "api-gateway" or "ai-service")
            ? "degraded"
            : (services.All(s => s.Status is "healthy" or "not_configured") ? "healthy" : "degraded");

        return new ServiceHealthResponse(checkedAt, overall, services);
    }

    public async Task<ObservabilityOverviewResponse> GetOverviewAsync(Guid userId, CancellationToken ct)
    {
        var serviceHealth = await GetServiceHealthAsync(userId, ct);
        var (promHealthy, _, _) = await CheckPrometheusServerAsync(ct);
        var targets = promHealthy
            ? await FetchTargetsAsync(ct)
            : new PrometheusTargetSummaryDto(false, 0, 0, 0, []);
        var alerts = promHealthy
            ? await FetchAlertsAsync(ct)
            : new AlertsSummaryDto(false, 0, 0, "Prometheus unavailable.", []);

        var recentExperiments = await _db.Experiments.AsNoTracking()
            .Where(e => e.OwnerId == userId)
            .OrderByDescending(e => e.CreatedAt)
            .Take(8)
            .ToListAsync(ct);

        var recentAgentRuns = await _db.AgentRuns.AsNoTracking()
            .Include(r => r.Conversation)
            .Where(r => r.Conversation.UserId == userId)
            .OrderByDescending(r => r.CreatedAt)
            .Take(6)
            .ToListAsync(ct);

        var executions = new List<RecentExecutionSummaryDto>();
        foreach (var e in recentExperiments)
        {
            long? dur = e.StartedAt.HasValue && e.CompletedAt.HasValue
                ? (long)Math.Max(0, (e.CompletedAt.Value - e.StartedAt.Value).TotalMilliseconds)
                : null;
            executions.Add(new RecentExecutionSummaryDto(
                e.Id.ToString(),
                "AutoML",
                e.Name,
                e.Status.ToString(),
                e.LangfuseTraceId,
                e.StartedAt ?? e.CreatedAt,
                e.CompletedAt,
                dur,
                e.ErrorMessage));
        }

        foreach (var r in recentAgentRuns)
        {
            long? dur = r.StartedAt.HasValue && r.CompletedAt.HasValue
                ? (long)Math.Max(0, (r.CompletedAt.Value - r.StartedAt.Value).TotalMilliseconds)
                : null;
            executions.Add(new RecentExecutionSummaryDto(
                r.Id.ToString(),
                "Chatbot",
                r.Conversation.Title,
                r.Status.ToString(),
                r.LangfuseTraceId,
                r.StartedAt ?? r.CreatedAt,
                r.CompletedAt,
                dur,
                r.ErrorMessage));
        }

        var orderedExecs = executions.OrderByDescending(x => x.StartedAt ?? DateTime.MinValue).Take(10).ToList();
        var failedExecs = executions
            .Where(x => string.Equals(x.Status, "Failed", StringComparison.OrdinalIgnoreCase))
            .OrderByDescending(x => x.StartedAt ?? DateTime.MinValue)
            .Take(8)
            .ToList();

        var recentReports = await _db.MlExecutionReports.AsNoTracking()
            .Where(r => r.OwnerId == userId)
            .OrderByDescending(r => r.CreatedAt)
            .Take(8)
            .Select(r => MlReportService.MapSummary(r))
            .ToListAsync(ct);

        var infraStatus = !promHealthy
            ? "prometheus_unavailable"
            : (targets.UnhealthyTargets > 0 || alerts.ActiveAlertsCount > 0 ? "degraded" : "healthy");

        return new ObservabilityOverviewResponse(
            DateTime.UtcNow,
            infraStatus,
            promHealthy,
            targets.HealthyTargets,
            targets.TotalTargets,
            alerts.ActiveAlertsCount,
            alerts.AlertingConfigured,
            serviceHealth.Services,
            orderedExecs,
            failedExecs,
            recentReports,
            alerts.Alerts);
    }

    // ───────────────────────── Prometheus HTTP API Helpers ─────────────────────────

    internal async Task<(bool Healthy, string Status, string? Error)> CheckPrometheusServerAsync(CancellationToken ct)
    {
        try
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(_options.TimeoutSeconds, 1, 60)));
            using var resp = await _http.GetAsync("-/healthy", timeoutCts.Token);
            if (resp.IsSuccessStatusCode)
                return (true, "connected", null);
            return (false, "unavailable", $"Prometheus health endpoint returned HTTP {(int)resp.StatusCode}.");
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            return (false, "timeout", "Prometheus health check timed out.");
        }
        catch (Exception ex)
        {
            return (false, "unavailable", $"Prometheus server unreachable: {ex.Message}");
        }
    }

    private async Task<PrometheusTargetSummaryDto> FetchTargetsAsync(CancellationToken ct)
    {
        try
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(_options.TimeoutSeconds, 1, 60)));
            using var resp = await _http.GetAsync("api/v1/targets?state=active", timeoutCts.Token);
            if (!resp.IsSuccessStatusCode)
                return new PrometheusTargetSummaryDto(true, 0, 0, 0, []);

            var body = await resp.Content.ReadAsStringAsync(timeoutCts.Token);
            return ParseTargetsJson(body);
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "Failed to query Prometheus /api/v1/targets");
            return new PrometheusTargetSummaryDto(true, 0, 0, 0, []);
        }
    }

    internal static PrometheusTargetSummaryDto ParseTargetsJson(string json)
    {
        var list = new List<PrometheusTargetHealthDto>();
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.TryGetProperty("data", out var data) &&
            data.TryGetProperty("activeTargets", out var active) &&
            active.ValueKind == JsonValueKind.Array)
        {
            foreach (var item in active.EnumerateArray())
            {
                var labels = item.TryGetProperty("labels", out var lbl) && lbl.ValueKind == JsonValueKind.Object ? lbl : default;
                var job = labels.ValueKind == JsonValueKind.Object && labels.TryGetProperty("job", out var jb) ? jb.GetString() ?? "unknown" : "unknown";
                var instance = labels.ValueKind == JsonValueKind.Object && labels.TryGetProperty("instance", out var inst) ? inst.GetString() ?? "unknown" : "unknown";
                var health = item.TryGetProperty("health", out var h) ? h.GetString() ?? "unknown" : "unknown";
                var scrapeUrlRaw = item.TryGetProperty("scrapeUrl", out var su) ? su.GetString() ?? "" : "";
                var scrapeUrl = SanitizeScrapeUrl(scrapeUrlRaw);
                DateTime? lastScrape = item.TryGetProperty("lastScrape", out var ls) && DateTime.TryParse(ls.GetString(), out var parsedDt)
                    ? parsedDt.ToUniversalTime()
                    : null;
                var dur = item.TryGetProperty("lastScrapeDuration", out var lsd) && lsd.ValueKind == JsonValueKind.Number
                    ? lsd.GetDouble()
                    : 0.0;
                var lastErr = item.TryGetProperty("lastError", out var le) && le.ValueKind == JsonValueKind.String
                    ? le.GetString()
                    : null;
                var interval = item.TryGetProperty("scrapeInterval", out var si) && si.ValueKind == JsonValueKind.String
                    ? si.GetString() ?? "15s"
                    : "15s";

                list.Add(new PrometheusTargetHealthDto(
                    job,
                    instance,
                    health,
                    scrapeUrl,
                    lastScrape,
                    Math.Round(dur, 4),
                    string.IsNullOrWhiteSpace(lastErr) ? null : lastErr,
                    interval));
            }
        }

        var healthy = list.Count(t => string.Equals(t.Health, "up", StringComparison.OrdinalIgnoreCase));
        var unhealthy = list.Count - healthy;
        return new PrometheusTargetSummaryDto(true, list.Count, healthy, unhealthy, list);
    }

    private async Task<AlertsSummaryDto> FetchAlertsAsync(CancellationToken ct)
    {
        try
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(_options.TimeoutSeconds, 1, 60)));

            var rulesTask = _http.GetAsync("api/v1/rules?type=alert", timeoutCts.Token);
            var alertsTask = _http.GetAsync("api/v1/alerts", timeoutCts.Token);
            await Task.WhenAll(rulesTask, alertsTask);

            using var rulesResp = await rulesTask;
            using var alertsResp = await alertsTask;

            var ruleCount = 0;
            if (rulesResp.IsSuccessStatusCode)
            {
                var rulesBody = await rulesResp.Content.ReadAsStringAsync(timeoutCts.Token);
                using var rDoc = JsonDocument.Parse(rulesBody);
                if (rDoc.RootElement.TryGetProperty("data", out var rData) &&
                    rData.TryGetProperty("groups", out var groups) &&
                    groups.ValueKind == JsonValueKind.Array)
                {
                    foreach (var grp in groups.EnumerateArray())
                    {
                        if (grp.TryGetProperty("rules", out var rules) && rules.ValueKind == JsonValueKind.Array)
                            ruleCount += rules.GetArrayLength();
                    }
                }
            }

            var alerts = new List<PrometheusAlertDto>();
            if (alertsResp.IsSuccessStatusCode)
            {
                var alertsBody = await alertsResp.Content.ReadAsStringAsync(timeoutCts.Token);
                alerts = ParseAlertsJson(alertsBody);
            }

            var configured = ruleCount > 0 || alerts.Count > 0;
            var notice = configured
                ? null
                : "No Prometheus alerting rules or Alertmanager integrations are currently configured.";

            return new AlertsSummaryDto(configured, ruleCount, alerts.Count, notice, alerts);
        }
        catch (Exception ex)
        {
            _log.LogWarning(ex, "Failed to query Prometheus alert rules/alerts");
            return new AlertsSummaryDto(false, 0, 0, "Could not retrieve alert rules from Prometheus.", []);
        }
    }

    internal static List<PrometheusAlertDto> ParseAlertsJson(string json)
    {
        var list = new List<PrometheusAlertDto>();
        using var doc = JsonDocument.Parse(json);
        if (doc.RootElement.TryGetProperty("data", out var data) &&
            data.TryGetProperty("alerts", out var arr) &&
            arr.ValueKind == JsonValueKind.Array)
        {
            var now = DateTime.UtcNow;
            foreach (var a in arr.EnumerateArray())
            {
                var labels = a.TryGetProperty("labels", out var lbl) ? lbl : default;
                var annotations = a.TryGetProperty("annotations", out var ann) ? ann : default;
                var name = labels.ValueKind == JsonValueKind.Object && labels.TryGetProperty("alertname", out var an) ? an.GetString() ?? "Alert" : "Alert";
                var severity = labels.ValueKind == JsonValueKind.Object && labels.TryGetProperty("severity", out var sev) ? sev.GetString() ?? "warning" : "warning";
                var service = labels.ValueKind == JsonValueKind.Object && (labels.TryGetProperty("job", out var jb) || labels.TryGetProperty("service", out jb))
                    ? jb.GetString() ?? "platform"
                    : "platform";
                var state = a.TryGetProperty("state", out var st) ? st.GetString() ?? "firing" : "firing";
                DateTime? activeAt = a.TryGetProperty("activeAt", out var aa) && DateTime.TryParse(aa.GetString(), out var dt)
                    ? dt.ToUniversalTime()
                    : null;
                long? durSec = activeAt.HasValue ? Math.Max(0, (long)(now - activeAt.Value).TotalSeconds) : null;
                var desc = annotations.ValueKind == JsonValueKind.Object &&
                           (annotations.TryGetProperty("description", out var dEl) || annotations.TryGetProperty("summary", out dEl))
                    ? dEl.GetString() ?? ""
                    : "";
                list.Add(new PrometheusAlertDto(name, severity, state, service, activeAt, durSec, desc));
            }
        }
        return list;
    }

    private async Task<List<PromSeriesRaw>> QueryRangeAsync(string promQl, long startUnix, long endUnix, string step, CancellationToken ct)
    {
        try
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(_options.TimeoutSeconds, 1, 60)));
            var url = $"api/v1/query_range?query={Uri.EscapeDataString(promQl)}&start={startUnix}&end={endUnix}&step={Uri.EscapeDataString(step)}";
            using var resp = await _http.GetAsync(url, timeoutCts.Token);
            if (!resp.IsSuccessStatusCode)
                return [];

            var json = await resp.Content.ReadAsStringAsync(timeoutCts.Token);
            return ParseMatrixResult(json);
        }
        catch (Exception ex)
        {
            _log.LogDebug(ex, "Prometheus range query failed: {Query}", promQl);
            return [];
        }
    }

    private async Task<double?> QueryInstantAsync(string promQl, CancellationToken ct)
    {
        var items = await QueryInstantVectorAsync(promQl, ct);
        return items.Count > 0 ? items[0].Value : null;
    }

    private async Task<Dictionary<string, double>> QueryInstantVectorAsyncDict(string promQl, string labelKey, CancellationToken ct)
    {
        var items = await QueryInstantVectorAsync(promQl, ct);
        var dict = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
        foreach (var item in items)
        {
            var k = item.Labels.TryGetValue(labelKey, out var v) ? v : "default";
            dict[k] = Math.Round(item.Value, 3);
        }
        return dict;
    }

    private Task<Dictionary<string, double>> QueryInstantAsyncDict(string promQl, string key1, string key2, CancellationToken ct) =>
        Task.Run(async () =>
        {
            var items = await QueryInstantVectorAsync(promQl, ct);
            var dict = new Dictionary<string, double>(StringComparer.OrdinalIgnoreCase);
            foreach (var item in items)
            {
                var k1 = item.Labels.TryGetValue(key1, out var v1) ? v1 : "";
                var k2 = item.Labels.TryGetValue(key2, out var v2) ? v2 : "";
                var label = string.IsNullOrEmpty(k2) ? k1 : $"{k1} ({k2})";
                if (string.IsNullOrEmpty(label)) label = "instance";
                dict[label] = Math.Round(item.Value, 2);
            }
            return dict;
        }, ct);

    private async Task<List<(Dictionary<string, string> Labels, double Value)>> QueryInstantVectorAsync(string promQl, CancellationToken ct)
    {
        try
        {
            using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeoutCts.CancelAfter(TimeSpan.FromSeconds(Math.Clamp(_options.TimeoutSeconds, 1, 60)));
            var url = $"api/v1/query?query={Uri.EscapeDataString(promQl)}";
            using var resp = await _http.GetAsync(url, timeoutCts.Token);
            if (!resp.IsSuccessStatusCode)
                return [];

            var json = await resp.Content.ReadAsStringAsync(timeoutCts.Token);
            using var doc = JsonDocument.Parse(json);
            var outList = new List<(Dictionary<string, string>, double)>();
            if (doc.RootElement.TryGetProperty("data", out var data) &&
                data.TryGetProperty("result", out var res) &&
                res.ValueKind == JsonValueKind.Array)
            {
                foreach (var item in res.EnumerateArray())
                {
                    var labels = ReadLabels(item);
                    if (item.TryGetProperty("value", out var valArr) && valArr.ValueKind == JsonValueKind.Array && valArr.GetArrayLength() >= 2)
                    {
                        if (double.TryParse(valArr[1].GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var num) &&
                            double.IsFinite(num))
                        {
                            outList.Add((labels, num));
                        }
                    }
                }
            }
            return outList;
        }
        catch (Exception ex)
        {
            _log.LogDebug(ex, "Prometheus instant query failed: {Query}", promQl);
            return [];
        }
    }

    internal static List<PromSeriesRaw> ParseMatrixResult(string json)
    {
        var result = new List<PromSeriesRaw>();
        using var doc = JsonDocument.Parse(json);
        if (!doc.RootElement.TryGetProperty("data", out var data) ||
            !data.TryGetProperty("result", out var res) ||
            res.ValueKind != JsonValueKind.Array)
        {
            return result;
        }

        foreach (var item in res.EnumerateArray())
        {
            var labels = ReadLabels(item);
            var points = new List<MetricPointDto>();
            if (item.TryGetProperty("values", out var values) && values.ValueKind == JsonValueKind.Array)
            {
                foreach (var pair in values.EnumerateArray())
                {
                    if (pair.ValueKind != JsonValueKind.Array || pair.GetArrayLength() < 2)
                        continue;
                    var ts = pair[0].ValueKind == JsonValueKind.Number ? (long)pair[0].GetDouble() : 0L;
                    if (double.TryParse(pair[1].GetString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var val) &&
                        double.IsFinite(val))
                    {
                        points.Add(new MetricPointDto(ts, Math.Round(val, 4)));
                    }
                }
            }
            if (points.Count > 0)
                result.Add(new PromSeriesRaw(labels, points));
        }

        return result;
    }

    private static Dictionary<string, string> ReadLabels(JsonElement item)
    {
        var labels = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (item.TryGetProperty("metric", out var metric) && metric.ValueKind == JsonValueKind.Object)
        {
            foreach (var prop in metric.EnumerateObject())
            {
                if (prop.Value.ValueKind == JsonValueKind.String)
                    labels[prop.Name] = prop.Value.GetString() ?? "";
            }
        }
        return labels;
    }

    private static string SanitizeScrapeUrl(string raw)
    {
        if (Uri.TryCreate(raw, UriKind.Absolute, out var uri))
            return $"{uri.Scheme}://{uri.Host}:{uri.Port}{uri.AbsolutePath}";
        return raw;
    }

    private static double? LatestValue(List<PromSeriesRaw> series) =>
        series.Count > 0 && series[0].Points.Count > 0 ? series[0].Points[^1].Value : null;

    private static double? SumLatest(List<PromSeriesRaw> series)
    {
        if (series.Count == 0) return null;
        double sum = 0;
        var any = false;
        foreach (var s in series)
        {
            if (s.Points.Count > 0)
            {
                sum += s.Points[^1].Value;
                any = true;
            }
        }
        return any ? sum : null;
    }

    private static double? LatestTotalOrAvg(List<PromSeriesRaw> series, bool average)
    {
        if (series.Count == 0) return null;
        var vals = series.Where(s => s.Points.Count > 0).Select(s => s.Points[^1].Value).ToList();
        if (vals.Count == 0) return null;
        return average ? vals.Average() : vals.Sum();
    }

    private static List<MetricPointDto> AggregateSparkline(List<PromSeriesRaw> series, bool average, double scale = 1.0)
    {
        if (series.Count == 0) return [];
        if (series.Count == 1)
            return series[0].Points.Select(p => new MetricPointDto(p.TimestampUnix, Math.Round(p.Value * scale, 3))).ToList();

        var byTs = new SortedDictionary<long, List<double>>();
        foreach (var s in series)
        {
            foreach (var p in s.Points)
            {
                if (!byTs.TryGetValue(p.TimestampUnix, out var list))
                {
                    list = [];
                    byTs[p.TimestampUnix] = list;
                }
                list.Add(p.Value);
            }
        }
        return byTs.Select(kv => new MetricPointDto(
            kv.Key,
            Math.Round((average ? kv.Value.Average() : kv.Value.Sum()) * scale, 3))).ToList();
    }

    private static List<MetricPointDto> CombineSparklines(List<PromSeriesRaw> a, List<PromSeriesRaw> b, double scale = 1.0)
    {
        var map = new SortedDictionary<long, double>();
        foreach (var p in AggregateSparkline(a, average: false, scale: scale))
            map[p.TimestampUnix] = map.GetValueOrDefault(p.TimestampUnix) + p.Value;
        foreach (var p in AggregateSparkline(b, average: false, scale: scale))
            map[p.TimestampUnix] = map.GetValueOrDefault(p.TimestampUnix) + p.Value;
        return map.Select(kv => new MetricPointDto(kv.Key, Math.Round(kv.Value, 3))).ToList();
    }

    private static List<MetricSeriesDto> LabelSeries(List<PromSeriesRaw> raw, string baseName, params string[] labelKeys)
    {
        var list = new List<MetricSeriesDto>(raw.Count);
        foreach (var item in raw)
        {
            var suffixParts = labelKeys
                .Select(k => item.Labels.TryGetValue(k, out var v) ? v : null)
                .Where(v => !string.IsNullOrWhiteSpace(v))
                .ToList();
            var name = suffixParts.Count > 0 ? $"{baseName} · {string.Join(" / ", suffixParts)}" : baseName;
            list.Add(new MetricSeriesDto(name, item.Labels, item.Points));
        }
        return list;
    }

    private static List<MetricSeriesDto> ScaleSeries(List<MetricSeriesDto> items, double scale) =>
        items.Select(s => new MetricSeriesDto(
            s.Name,
            s.Labels,
            s.Points.Select(p => new MetricPointDto(p.TimestampUnix, Math.Round(p.Value * scale, 3))).ToList()))
            .ToList();

    private static string FormatBytes(double bytes)
    {
        if (bytes >= 1024 * 1024 * 1024) return $"{bytes / (1024 * 1024 * 1024):F2} GB";
        if (bytes >= 1024 * 1024) return $"{bytes / (1024 * 1024):F1} MB";
        if (bytes >= 1024) return $"{bytes / 1024:F1} KB";
        return $"{bytes:F0} B";
    }

    private static InfrastructureMonitoringResponse BuildUnavailableInfrastructure(
        string range, DateTime nowUtc, string status, string? error, long elapsedMs)
    {
        var emptySection = (string id, string title) =>
            new InfrastructureSectionDto(id, title, false, error ?? "Prometheus unavailable.", new Dictionary<string, object?>(), []);

        string[] kpiDefs =
        [
            "cpu_utilization", "memory_utilization", "disk_usage", "network_throughput",
            "container_availability", "api_availability", "request_rate", "error_rate"
        ];
        string[] kpiLabels =
        [
            "CPU Utilization", "Memory Utilization", "Disk Usage", "Network Throughput",
            "Container Availability", "API Availability", "Request Rate", "HTTP 5xx Error Rate"
        ];
        var kpis = kpiDefs.Zip(kpiLabels, (id, lbl) => new InfrastructureKpiDto(
            id, lbl, false, null, "", "Unavailable", "unavailable", null, [], error ?? "Prometheus server unavailable.")).ToList();

        return new InfrastructureMonitoringResponse(
            range,
            nowUtc,
            false,
            status,
            error,
            elapsedMs,
            kpis,
            emptySection("cpu", "CPU & Compute Saturation"),
            emptySection("memory", "Memory Utilization"),
            emptySection("storage", "Storage & Disk I/O"),
            emptySection("network", "Network & Connections"),
            emptySection("application", "Application & Containers"),
            new PrometheusTargetSummaryDto(false, 0, 0, 0, []),
            new AlertsSummaryDto(false, 0, 0, error ?? "Prometheus server unavailable.", []));
    }

    internal sealed record PromSeriesRaw(Dictionary<string, string> Labels, List<MetricPointDto> Points);
}
