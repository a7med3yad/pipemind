using System.ComponentModel.DataAnnotations;

namespace TheAnalyst.API.Configuration;

public sealed class PrometheusOptions
{
    public const string SectionName = "Prometheus";

    /// <summary>Base URL for Prometheus HTTP API (e.g. http://prometheus:9090/prometheus).</summary>
    public string? BaseUrl { get; set; }

    public string? Username { get; set; }
    public string? Password { get; set; }

    [Range(1, 60)]
    public int TimeoutSeconds { get; set; } = 8;

    [Range(0, 120)]
    public int CacheSeconds { get; set; } = 5;

    public string? AlertmanagerUrl { get; set; }

    public static string ResolveBaseUrl(IConfiguration config, IHostEnvironment env)
    {
        var configured = config["Prometheus:BaseUrl"] ?? config["PROMETHEUS_BASE_URL"];
        if (!string.IsNullOrWhiteSpace(configured))
            return configured.Trim().TrimEnd('/');

        return env.IsDevelopment()
            ? "http://localhost:9090"
            : "http://prometheus:9090/prometheus";
    }
}
