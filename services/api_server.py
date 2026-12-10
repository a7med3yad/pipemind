"""FastAPI HTTP service exposing PipeMind analytics and AutoML workflows for ASP.NET Core."""
from __future__ import annotations

from contextlib import asynccontextmanager
import hmac
import json
import logging
import time
from typing import Any
import uuid

from fastapi import Depends, FastAPI, File, Form, Header, HTTPException, Request, Response, UploadFile
from fastapi.responses import JSONResponse
from pydantic import BaseModel, Field

from config.settings import (
    cleanup_expired_temp_files,
    ensure_runtime_directories,
    settings,
    validate_startup_config,
)
from services.analytics.llm_qa import answer_analysis, answer_chat, render_html_to_pdf_bytes
from services.analytics.tabular_ops import (
    assess_quality,
    compute_metrics,
    detect_anomalies,
    execute_cleaning,
    forecast_monthly,
    load_tabular_bytes,
    preview_cleaning,
    profile_dataframe,
)
from services.automl_service import (
    get_experiment_artifact,
    get_experiment_logs,
    get_experiment_snapshot,
    resume_experiment_workflow,
    start_experiment_workflow,
)
from services.logging_config import configure_logging, log_context
from services.monitoring.metrics import record_http_request

log = logging.getLogger(__name__)


def verify_internal_key(x_internal_key: str | None = Header(default=None)) -> None:
    expected = settings.ai_service.api_key
    if not expected:
        return
    if not x_internal_key or not hmac.compare_digest(x_internal_key, expected):
        raise HTTPException(status_code=401, detail="Invalid or missing internal service key.")


@asynccontextmanager
async def _lifespan(_app: FastAPI):
    configure_logging(
        level=settings.logging.level,
        log_format=settings.logging.format,
        log_dir=settings.logging.log_dir,
        log_to_file=settings.logging.log_to_file,
    )
    ensure_runtime_directories(settings)
    if settings.runtime.app_env == "production" and not settings.ai_service.api_key:
        raise RuntimeError(
            "INTERNAL_AI_SERVICE_KEY / AI_SERVICE_API_KEY must be configured when APP_ENV=production."
        )
    cleanup_expired_temp_files(settings)
    yield


app = FastAPI(title="PipeMind AI & AutoML Service", version="1.0.0", lifespan=_lifespan)


@app.middleware("http")
async def _correlation_middleware(request: Request, call_next):
    corr = request.headers.get("X-Correlation-Id") or uuid.uuid4().hex[:12]
    started = time.perf_counter()
    route = request.scope.get("route")
    route_path = getattr(route, "path", request.url.path)
    status_code = 500
    with log_context(run_id=corr):
        response = await call_next(request)
        status_code = response.status_code
    record_http_request(request.method, route_path, status_code, time.perf_counter() - started)
    response.headers["X-Correlation-Id"] = corr
    return response


@app.get("/health")
def health() -> dict[str, Any]:
    return {"status": "healthy", "service": "pipemind-ai"}


@app.get("/health/live")
def health_live() -> dict[str, Any]:
    return {"status": "alive", "service": "pipemind-ai"}


@app.get("/health/ready")
def health_ready() -> JSONResponse:
    notices = validate_startup_config(settings, require_e2b=False, require_llms=False)
    # Core libraries must import and directories must exist
    ensure_runtime_directories(settings)
    return JSONResponse(
        status_code=200,
        content={
            "status": "ready",
            "automl_configured": len(validate_startup_config(settings, require_e2b=True, require_llms=True)) == 0,
            "notices": notices,
        },
    )


async def _read_upload_df(file: UploadFile):
    content = await file.read()
    try:
        return load_tabular_bytes(content, file.filename or "dataset.csv")
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:
        raise HTTPException(status_code=400, detail=f"Failed to parse dataset file: {exc}") from exc


def _parse_request_str(request_str: str | None) -> dict[str, Any]:
    if not request_str or not request_str.strip():
        return {}
    try:
        parsed = json.loads(request_str)
        return parsed if isinstance(parsed, dict) else {"operations": parsed}
    except json.JSONDecodeError as exc:
        raise HTTPException(status_code=400, detail=f"Invalid request JSON: {exc}") from exc


# ── Tabular Analytics Endpoints (called by existing TheAnalyst.API AiServiceClient) ──

@app.post("/api/v1/profile", dependencies=[Depends(verify_internal_key)])
async def endpoint_profile(file: UploadFile = File(...)) -> dict[str, Any]:
    df = await _read_upload_df(file)
    return profile_dataframe(df)


@app.post("/api/v1/quality", dependencies=[Depends(verify_internal_key)])
async def endpoint_quality(file: UploadFile = File(...)) -> dict[str, Any]:
    df = await _read_upload_df(file)
    return assess_quality(df)


@app.post("/api/v1/metrics", dependencies=[Depends(verify_internal_key)])
async def endpoint_metrics(
    file: UploadFile = File(...),
    request_str: str = Form("{}"),
) -> dict[str, Any]:
    df = await _read_upload_df(file)
    req = _parse_request_str(request_str)
    try:
        return compute_metrics(df, req)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/v1/anomalies", dependencies=[Depends(verify_internal_key)])
async def endpoint_anomalies(
    file: UploadFile = File(...),
    request_str: str = Form("{}"),
) -> dict[str, Any]:
    df = await _read_upload_df(file)
    req = _parse_request_str(request_str)
    return detect_anomalies(df, req)


@app.post("/api/v1/forecast", dependencies=[Depends(verify_internal_key)])
async def endpoint_forecast(
    file: UploadFile = File(...),
    request_str: str = Form("{}"),
) -> dict[str, Any]:
    df = await _read_upload_df(file)
    req = _parse_request_str(request_str)
    try:
        return forecast_monthly(df, req)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/v1/cleaning/preview", dependencies=[Depends(verify_internal_key)])
async def endpoint_cleaning_preview(
    file: UploadFile = File(...),
    request_str: str = Form("{}"),
) -> dict[str, Any]:
    df = await _read_upload_df(file)
    req = _parse_request_str(request_str)
    try:
        return preview_cleaning(df, req)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.post("/api/v1/cleaning/execute", dependencies=[Depends(verify_internal_key)])
async def endpoint_cleaning_execute(
    file: UploadFile = File(...),
    request_str: str = Form("{}"),
) -> Response:
    df = await _read_upload_df(file)
    req = _parse_request_str(request_str)
    try:
        csv_bytes, _meta = execute_cleaning(df, req)
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return Response(content=csv_bytes, media_type="text/csv")


@app.post("/api/v1/ai/analyze", dependencies=[Depends(verify_internal_key)])
async def endpoint_ai_analyze(request: Request) -> dict[str, Any]:
    payload = await request.json()
    return answer_analysis(payload if isinstance(payload, dict) else {})


@app.post("/api/v1/ai/chat", dependencies=[Depends(verify_internal_key)])
async def endpoint_ai_chat(request: Request) -> dict[str, Any]:
    payload = await request.json()
    return answer_chat(payload if isinstance(payload, dict) else {})


class RenderPdfRequest(BaseModel):
    html: str = Field(..., min_length=1)


@app.post("/api/v1/reports/pdf", dependencies=[Depends(verify_internal_key)])
def endpoint_render_pdf(req: RenderPdfRequest) -> Response:
    pdf_bytes = render_html_to_pdf_bytes(req.html)
    return Response(content=pdf_bytes, media_type="application/pdf")


# ── AutoML Experiment Endpoints (LangGraph + E2B) ──

@app.post("/api/v1/automl/experiments/start", dependencies=[Depends(verify_internal_key)])
async def endpoint_automl_start(
    file: UploadFile = File(...),
    experiment_id: str = Form(...),
    thread_id: str = Form(...),
    objective: str = Form(...),
) -> dict[str, Any]:
    raw_bytes = await file.read()
    try:
        return start_experiment_workflow(
            experiment_id=experiment_id,
            thread_id=thread_id,
            objective=objective,
            file_bytes=raw_bytes,
            filename=file.filename or "dataset.csv",
        )
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:
        log.exception("AutoML experiment start failed")
        raise HTTPException(status_code=500, detail=f"AutoML start failed: {exc}") from exc


class ResumeExperimentRequest(BaseModel):
    decision: Any = None
    do_retry: bool = False


@app.post("/api/v1/automl/experiments/{thread_id}/resume", dependencies=[Depends(verify_internal_key)])
def endpoint_automl_resume(thread_id: str, req: ResumeExperimentRequest) -> dict[str, Any]:
    try:
        return resume_experiment_workflow(
            thread_id=thread_id,
            decision=req.decision,
            do_retry=req.do_retry,
        )
    except FileNotFoundError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    except Exception as exc:
        log.exception("AutoML experiment resume failed for thread %s", thread_id)
        raise HTTPException(status_code=500, detail=f"AutoML resume failed: {exc}") from exc


@app.get("/api/v1/automl/experiments/{thread_id}/status", dependencies=[Depends(verify_internal_key)])
def endpoint_automl_status(thread_id: str) -> dict[str, Any]:
    try:
        return get_experiment_snapshot(thread_id)
    except FileNotFoundError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.get("/api/v1/automl/experiments/{thread_id}/logs", dependencies=[Depends(verify_internal_key)])
def endpoint_automl_logs(thread_id: str) -> dict[str, Any]:
    try:
        return get_experiment_logs(thread_id)
    except FileNotFoundError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc


@app.get("/api/v1/automl/experiments/{thread_id}/artifacts/{artifact_kind}", dependencies=[Depends(verify_internal_key)])
def endpoint_automl_artifact(thread_id: str, artifact_kind: str) -> Response:
    try:
        data, media_type, download_name = get_experiment_artifact(thread_id, artifact_kind)
    except FileNotFoundError as exc:
        raise HTTPException(status_code=404, detail=str(exc)) from exc
    except ValueError as exc:
        raise HTTPException(status_code=400, detail=str(exc)) from exc
    return Response(
        content=data,
        media_type=media_type,
        headers={"Content-Disposition": f'attachment; filename="{download_name}"'},
    )
