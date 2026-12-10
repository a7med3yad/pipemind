using System.Security.Claims;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using TheAnalyst.API.Application.Abstraction;
using TheAnalyst.API.Common;
using TheAnalyst.API.Domain.Enums;
using TheAnalyst.API.Dtos;
using TheAnalyst.API.Services;

namespace TheAnalyst.API.Controller;

[ApiController]
[Route("api/v1/ml-reports")]
[Authorize]
public class MlReportController : ControllerBase
{
    private readonly IMlReportService _reports;
    private readonly IExperimentService _experiments;

    public MlReportController(IMlReportService reports, IExperimentService experiments)
    {
        _reports = reports;
        _experiments = experiments;
    }

    /// <summary>List ML execution reports with search, service, status, and date filtering (newest first).</summary>
    [HttpGet]
    [ProducesResponseType(typeof(PagedResponse<MlExecutionReportSummaryDto>), StatusCodes.Status200OK)]
    public async Task<IActionResult> List(
        [FromQuery] string? search = null,
        [FromQuery] string? serviceType = null,
        [FromQuery] string? status = null,
        [FromQuery] DateTime? from = null,
        [FromQuery] DateTime? to = null,
        [FromQuery] PaginationParams? paging = null,
        CancellationToken ct = default)
    {
        paging ??= new PaginationParams();
        var result = await _reports.ListAsync(
            GetUserId(),
            search,
            serviceType,
            status,
            from?.ToUniversalTime(),
            to?.ToUniversalTime(),
            paging.Page,
            paging.PageSize,
            ct);
        return Ok(result);
    }

    /// <summary>Get ML execution report metadata.</summary>
    [HttpGet("{reportId:guid}")]
    [ProducesResponseType(typeof(MlExecutionReportSummaryDto), StatusCodes.Status200OK)]
    public async Task<IActionResult> Get(Guid reportId, CancellationToken ct)
    {
        var (report, forbidden) = await _reports.GetAuthorizedAsync(GetUserId(), reportId, ct);
        if (forbidden) return Forbid();
        if (report is null) return NotFound(new { message = "ML execution report not found." });
        return Ok(MlReportService.MapSummary(report));
    }

    /// <summary>Get structured preview and Markdown content for an ML execution report.</summary>
    [HttpGet("{reportId:guid}/preview")]
    [ProducesResponseType(typeof(MlExecutionReportPreviewResponse), StatusCodes.Status200OK)]
    public async Task<IActionResult> Preview(Guid reportId, CancellationToken ct)
    {
        var (report, forbidden, preview) = await _reports.GetPreviewAsync(GetUserId(), reportId, ct);
        if (forbidden) return Forbid();
        if (report is null || preview is null) return NotFound(new { message = "ML execution report not found." });
        return Ok(preview);
    }

    /// <summary>Stream-download an ML execution report in PDF or Markdown format.</summary>
    [HttpGet("{reportId:guid}/download")]
    public async Task<IActionResult> Download(
        Guid reportId,
        [FromQuery] string format = "pdf",
        CancellationToken ct = default)
    {
        var (stream, contentType, fileName, report, forbidden, error) =
            await _reports.OpenDownloadStreamAsync(GetUserId(), reportId, format, ct);

        if (forbidden) return Forbid();
        if (report is null) return NotFound(new { message = error ?? "Report not found." });
        if (stream is null)
        {
            if (report.Status != MlExecutionReportStatus.Ready)
                return Conflict(new { message = error ?? "Report is not ready for download." });
            if (error is not null && error.Contains("Unsupported", StringComparison.OrdinalIgnoreCase))
                return BadRequest(new { message = error });
            return NotFound(new { message = error ?? "Report file is missing." });
        }

        return File(stream, contentType!, fileName!, enableRangeProcessing: true);
    }

    /// <summary>Safely retry failed report generation or refresh Langfuse trace data.</summary>
    [HttpPost("{reportId:guid}/retry")]
    [ProducesResponseType(typeof(MlExecutionReportSummaryDto), StatusCodes.Status202Accepted)]
    public async Task<IActionResult> Retry(Guid reportId, CancellationToken ct)
    {
        var (report, forbidden) = await _reports.RetryAsync(GetUserId(), reportId, ct);
        if (forbidden) return Forbid();
        if (report is null) return NotFound(new { message = "ML execution report not found." });
        return Accepted($"/api/v1/ml-reports/{report.Id}", MlReportService.MapSummary(report));
    }

    /// <summary>Idempotently ensure an execution report exists for a completed/failed AutoML experiment.</summary>
    [HttpPost("experiments/{experimentId:guid}/ensure")]
    [ProducesResponseType(typeof(MlExecutionReportSummaryDto), StatusCodes.Status200OK)]
    public async Task<IActionResult> EnsureForExperiment(Guid experimentId, CancellationToken ct)
    {
        var exp = await _experiments.GetAsync(GetUserId(), experimentId, ct);
        if (exp is null) return NotFound(new { message = "Experiment not found." });
        if (exp.Status is not (ExperimentStatus.Completed or ExperimentStatus.Failed))
            return Conflict(new { message = $"Experiment is currently '{exp.Status}'. Final reports are only generated after terminal completion." });

        var report = await _reports.EnqueueForExperimentAsync(exp, ct);
        return Ok(MlReportService.MapSummary(report));
    }

    private Guid GetUserId() =>
        Guid.Parse(User.FindFirstValue(ClaimTypes.NameIdentifier) ?? User.FindFirstValue("sub")!);
}
