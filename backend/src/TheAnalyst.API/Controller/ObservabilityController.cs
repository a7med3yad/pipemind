using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TheAnalyst.API.Application.Abstraction;
using TheAnalyst.API.Dtos;

namespace TheAnalyst.API.Controller;

[ApiController]
[Route("api/v1/observability")]
[Authorize]
public class ObservabilityController : ControllerBase
{
    private readonly IPrometheusMonitoringService _monitoring;

    public ObservabilityController(IPrometheusMonitoringService monitoring) => _monitoring = monitoring;

    /// <summary>Unified observability overview: Prometheus health, services, recent executions, alerts, and reports.</summary>
    [HttpGet("overview")]
    [ProducesResponseType(typeof(ObservabilityOverviewResponse), StatusCodes.Status200OK)]
    public async Task<IActionResult> Overview(CancellationToken ct)
    {
        var result = await _monitoring.GetOverviewAsync(GetUserId(), ct);
        return Ok(result);
    }

    /// <summary>Real-time Prometheus infrastructure monitoring metrics for the selected time range (5m, 15m, 30m, 1h, 6h, 24h).</summary>
    [HttpGet("infrastructure")]
    [ProducesResponseType(typeof(InfrastructureMonitoringResponse), StatusCodes.Status200OK)]
    public async Task<IActionResult> Infrastructure([FromQuery] string range = "15m", CancellationToken ct = default)
    {
        var result = await _monitoring.GetInfrastructureAsync(range, ct);
        return Ok(result);
    }

    /// <summary>Operational health summary across PipeMind ML and core platform services.</summary>
    [HttpGet("services")]
    [ProducesResponseType(typeof(ServiceHealthResponse), StatusCodes.Status200OK)]
    public async Task<IActionResult> Services(CancellationToken ct)
    {
        var result = await _monitoring.GetServiceHealthAsync(GetUserId(), ct);
        return Ok(result);
    }

    private Guid GetUserId() =>
        Guid.Parse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub")!);
}
