"""Unified ML Execution Report builder & PipeMind-branded PDF/Markdown renderer."""
from __future__ import annotations

from datetime import datetime, timezone
import logging
from pathlib import Path
import tempfile
from typing import Any
from xml.sax.saxutils import escape

from reportlab.graphics.shapes import Drawing, Rect, String
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import ParagraphStyle
from reportlab.lib.units import mm
from reportlab.platypus import HRFlowable, KeepTogether, Paragraph, SimpleDocTemplate, Spacer, Table, TableStyle

from agents.reporting.md_to_pdf import (
    ACCENT,
    AMBER_BG,
    BORDER,
    DARK_BROWN,
    GREEN_BG,
    INK,
    MUTED,
    NAVY,
    PALE,
    PRIMARY,
    RED_BG,
    SOFT_BEIGE,
    ST,
    _inline,
    markdown_to_story,
)
from services.tracking.tracing import fetch_langfuse_trace, sanitize

log = logging.getLogger(__name__)


def _fmt_duration(duration_ms: Any) -> str:
    if not isinstance(duration_ms, (int, float)) or duration_ms < 0:
        return "Not recorded"
    if duration_ms < 1000:
        return f"{int(duration_ms)} ms"
    secs = duration_ms / 1000.0
    if secs < 60:
        return f"{secs:.2f} s"
    mins = int(secs // 60)
    rem = secs % 60
    return f"{mins}m {rem:.1f}s"


def _compute_duration_ms(started_at: str | None, completed_at: str | None, explicit_ms: Any) -> int | None:
    if isinstance(explicit_ms, (int, float)) and explicit_ms >= 0:
        return int(explicit_ms)
    if started_at and completed_at:
        try:
            s = datetime.fromisoformat(str(started_at).replace("Z", "+00:00"))
            c = datetime.fromisoformat(str(completed_at).replace("Z", "+00:00"))
            return max(0, int((c - s).total_seconds() * 1000))
        except Exception:
            return None
    return None


def _build_span_hierarchy(observations: list[dict[str, Any]], local_spans: list[dict[str, Any]]) -> list[dict[str, Any]]:
    source = observations if observations else [
        {
            "id": str(sp.get("id") or ""),
            "parent_id": sp.get("parent_id"),
            "name": str(sp.get("name") or "span"),
            "type": str(sp.get("kind") or "span"),
            "level": "ERROR" if sp.get("status") == "error" else "DEFAULT",
            "status_message": sp.get("error"),
            "model": (sp.get("metadata") or {}).get("model"),
            "latency_ms": round(float(sp["duration_s"]) * 1000.0, 2) if isinstance(sp.get("duration_s"), (int, float)) else None,
            "usage": (sp.get("metadata") or {}).get("usage"),
            "cost_usd": None,
            "started_at": sp.get("started_at"),
            "source": "local_tracer",
        }
        for sp in local_spans
    ]
    by_id = {item["id"]: i for i, item in enumerate(source) if item.get("id")}
    depths: dict[str, int] = {}
    for item in source:
        depth = 0
        cur = item.get("parent_id")
        seen = set()
        while cur and cur in by_id and cur not in seen and depth < 8:
            seen.add(cur)
            depth += 1
            cur = source[by_id[cur]].get("parent_id")
        depths[item.get("id", "")] = depth
    return [{**item, "depth": depths.get(item.get("id", ""), 0)} for item in source]


def _resolve_automl_markdown(automl: dict[str, Any] | None) -> str | None:
    if not isinstance(automl, dict):
        return None
    report_meta = automl.get("report") if isinstance(automl.get("report"), dict) else {}
    inline_md = automl.get("existing_markdown") or report_meta.get("markdown")
    if isinstance(inline_md, str) and inline_md.strip():
        return inline_md
    raw_path = report_meta.get("markdown_path")
    if not isinstance(raw_path, str) or not raw_path.strip():
        return None
    try:
        from config import ensure_within_directory, get_settings

        settings = get_settings()
        candidate = Path(raw_path).resolve()
        for root in (settings.reports_dir, settings.output_dir):
            root_path = Path(root).resolve()
            try:
                safe = ensure_within_directory(candidate, root_path)
                if safe.is_file():
                    return safe.read_text(encoding="utf-8", errors="replace")
            except Exception:
                continue
    except Exception:
        return None
    return None


def _extract_automl_details(automl: dict[str, Any]) -> tuple[dict[str, Any], dict[str, Any], list[dict[str, Any]]]:
    results = automl.get("results") if isinstance(automl.get("results"), dict) else {}
    manifest = automl.get("manifest") if isinstance(automl.get("manifest"), dict) else {}
    logs = automl.get("logs") if isinstance(automl.get("logs"), dict) else {}
    report_meta = automl.get("report") if isinstance(automl.get("report"), dict) else {}
    models_raw = results.get("models") if isinstance(results.get("models"), list) else []
    best_id = results.get("best_model_id") or manifest.get("model_id")
    primary_metric = results.get("primary_metric") or automl.get("primary_metric")

    best_model = next(
        (m for m in models_raw if isinstance(m, dict) and m.get("model_id") == best_id),
        models_raw[0] if models_raw and isinstance(models_raw[0], dict) else {},
    )
    model_comparison = []
    for m in models_raw:
        if not isinstance(m, dict):
            continue
        metrics = m.get("metrics") if isinstance(m.get("metrics"), dict) else {}
        model_comparison.append({
            "model_id": m.get("model_id"),
            "model_name": m.get("model_name") or m.get("algorithm"),
            "algorithm": m.get("algorithm"),
            "is_selected": m.get("model_id") == best_id,
            "primary_score": metrics.get(primary_metric) if primary_metric else None,
            "metrics": metrics,
        })

    workflow = logs.get("workflow") if isinstance(logs.get("workflow"), dict) else {}
    stages = workflow.get("stages") if isinstance(workflow.get("stages"), list) else []
    errors = list(logs.get("errors") or []) if isinstance(logs.get("errors"), list) else []
    if isinstance(logs.get("workflow_error"), dict) and logs["workflow_error"].get("message"):
        errors.append(logs["workflow_error"]["message"])
    if report_meta.get("fallback_reason"):
        errors.append(f"AutoML planner fallback used ({report_meta.get('pdf_method') or 'fallback'}): {report_meta['fallback_reason']}")
    elif report_meta.get("pdf_error"):
        errors.append(f"AutoML PDF generator note: {report_meta['pdf_error']}")

    service_results = {
        "selected_algorithm": best_model.get("algorithm") or manifest.get("algorithm"),
        "best_model_name": results.get("best_model_name") or best_model.get("model_name") or manifest.get("model_name"),
        "best_model_id": best_id,
        "primary_metric": primary_metric,
        "validation_score": results.get("best_metric_value"),
        "test_score": results.get("best_test_metric_value"),
        "critic_verdict": results.get("critic_verdict"),
        "critic_warning": results.get("critic_warning"),
        "evaluation_metrics": best_model.get("metrics") if isinstance(best_model.get("metrics"), dict) else {},
        "model_comparison": model_comparison,
        "training_configuration": {
            "task_type": automl.get("task_type") or manifest.get("task_type"),
            "target_column": automl.get("target_column") or manifest.get("target_column"),
            "selected_features": manifest.get("selected_features") or manifest.get("expected_features") or [],
            "objective": automl.get("objective"),
        },
        "artifact_reference": automl.get("artifact_storage_key") or report_meta.get("pdf_path"),
        "pdf_generation": {
            "status": report_meta.get("pdf_status"),
            "method": report_meta.get("pdf_method"),
            "fallback_reason": report_meta.get("fallback_reason"),
        } if report_meta else None,
    }
    exec_meta = {
        "configuration": service_results["training_configuration"],
        "stages": stages,
        "errors": errors,
    }
    return service_results, exec_meta, model_comparison


def build_execution_report(payload: dict[str, Any]) -> dict[str, Any]:
    """Build structured JSON report, Markdown, and PDF bytes for any PipeMind ML execution."""
    service_type = str(payload.get("service_type") or "AutoML")
    execution_id = str(payload.get("execution_id") or "")
    execution_status = str(payload.get("execution_status") or "Completed")
    report_name = str(payload.get("report_name") or f"{service_type} Execution Report").strip()
    started_at = payload.get("started_at")
    completed_at = payload.get("completed_at")
    duration_ms = _compute_duration_ms(started_at, completed_at, payload.get("duration_ms"))
    generated_at = datetime.now(timezone.utc).isoformat(timespec="seconds")

    trace_id = str(payload.get("langfuse_trace_id") or "").strip()
    session_id = payload.get("langfuse_session_id")
    local_spans = payload.get("local_spans") if isinstance(payload.get("local_spans"), list) else []

    langfuse_trace = payload.get("langfuse_trace")
    if not isinstance(langfuse_trace, dict):
        langfuse_trace = fetch_langfuse_trace(trace_id, session_id=session_id, local_spans=local_spans)

    observations = langfuse_trace.get("observations") if isinstance(langfuse_trace.get("observations"), list) else []
    span_hierarchy = _build_span_hierarchy(observations, local_spans)
    llm_calls = langfuse_trace.get("llm_calls") if isinstance(langfuse_trace.get("llm_calls"), list) else []
    token_usage = langfuse_trace.get("token_usage") if isinstance(langfuse_trace.get("token_usage"), dict) else {}
    total_cost_usd = langfuse_trace.get("total_cost_usd")

    dataset = payload.get("dataset") if isinstance(payload.get("dataset"), dict) else None
    automl = payload.get("automl") if isinstance(payload.get("automl"), dict) else None
    chatbot = payload.get("chatbot") if isinstance(payload.get("chatbot"), dict) else None
    job = payload.get("job") if isinstance(payload.get("job"), dict) else None

    stages: list[dict[str, Any]] = []
    errors_and_warnings: list[str] = []
    configuration: dict[str, Any] = {}
    model_info: dict[str, Any] = {}
    service_results: dict[str, Any] = {}
    model_performance: dict[str, Any] = {}

    if service_type.lower() == "automl" and automl is not None:
        service_results, exec_meta, comparison = _extract_automl_details(automl)
        stages = exec_meta["stages"]
        errors_and_warnings.extend(str(e) for e in exec_meta["errors"] if e)
        if service_results.get("critic_warning"):
            errors_and_warnings.append(str(service_results["critic_warning"]))
        configuration = exec_meta["configuration"]
        model_info = {
            "best_model_name": service_results.get("best_model_name"),
            "algorithm": service_results.get("selected_algorithm"),
            "model_id": service_results.get("best_model_id"),
            "models_evaluated": len(comparison),
        }
        model_performance = {
            "primary_metric": service_results.get("primary_metric"),
            "validation_score": service_results.get("validation_score"),
            "test_score": service_results.get("test_score"),
            "evaluation_metrics": service_results.get("evaluation_metrics"),
        }
        if execution_status.lower() == "completed" and service_results.get("best_model_name"):
            outcome = (
                f"AutoML pipeline completed successfully. Selected {service_results['best_model_name']}"
                + (
                    f" ({service_results['primary_metric']}={service_results['test_score']:.4f})"
                    if isinstance(service_results.get("test_score"), (int, float)) and service_results.get("primary_metric")
                    else ""
                )
                + "."
            )
        elif execution_status.lower() == "failed":
            outcome = f"AutoML execution failed: {automl.get('error_message') or 'See error diagnostics below.'}"
        else:
            outcome = f"AutoML execution finished with status '{execution_status}'."
    elif service_type.lower() == "chatbot" and chatbot is not None:
        tools = chatbot.get("tool_executions") if isinstance(chatbot.get("tool_executions"), list) else []
        if chatbot.get("error_message"):
            errors_and_warnings.append(str(chatbot["error_message"]))
        configuration = {
            "conversation_id": chatbot.get("conversation_id"),
            "conversation_title": chatbot.get("conversation_title"),
            "max_tool_calls": chatbot.get("max_tool_calls"),
        }
        model_info = {
            "models_used": langfuse_trace.get("metadata", {}).get("models_used") or ([chatbot["model"]] if chatbot.get("model") else []),
        }
        stages = [
            {
                "name": t.get("tool_name") or "tool",
                "status": t.get("status") or "Completed",
                "duration_ms": t.get("duration_ms"),
            }
            for t in tools if isinstance(t, dict)
        ]
        service_results = {
            "conversation_title": chatbot.get("conversation_title"),
            "user_query": sanitize(chatbot.get("user_query")),
            "assistant_response": sanitize(chatbot.get("assistant_response")),
            "tool_calls_count": len(tools),
            "tool_executions": sanitize(tools),
        }
        outcome = (
            f"Chatbot agent run completed with {len(tools)} tool call(s)."
            if execution_status.lower() == "completed"
            else f"Chatbot agent run failed: {chatbot.get('error_message') or 'See error diagnostics.'}"
        )
    else:
        job_data = job or {}
        if job_data.get("error_message"):
            errors_and_warnings.append(str(job_data["error_message"]))
        configuration = sanitize(job_data.get("parameters") or {})
        service_results = {
            "job_type": job_data.get("job_type") or service_type,
            "result_summary": sanitize(job_data.get("result")),
        }
        outcome = (
            f"{service_type} execution completed successfully."
            if execution_status.lower() == "completed"
            else f"{service_type} execution finished with status '{execution_status}'."
        )

    for lf_err in langfuse_trace.get("errors") or []:
        if isinstance(lf_err, dict) and lf_err.get("message"):
            errors_and_warnings.append(f"[Langfuse:{lf_err.get('name', 'span')}] {lf_err['message']}")

    if payload.get("execution_error"):
        err_str = str(payload["execution_error"])
        if err_str not in errors_and_warnings:
            errors_and_warnings.insert(0, err_str)

    # Derive stage-level or LLM token stats cleanly without fabrication
    llm_tokens_total = token_usage.get("total_tokens") if isinstance(token_usage.get("total_tokens"), int) else None
    if llm_tokens_total == 0 and not llm_calls:
        llm_tokens_total = (chatbot or {}).get("tokens_used") if chatbot else None

    structured = {
        "schema_version": "1.0",
        "report_name": report_name,
        "service_type": service_type,
        "generated_at": generated_at,
        "executive_summary": {
            "service_name": service_type,
            "execution_id": execution_id,
            "execution_status": execution_status,
            "start_time": started_at,
            "completion_time": completed_at,
            "total_duration_ms": duration_ms,
            "total_duration_display": _fmt_duration(duration_ms),
            "high_level_outcome": outcome,
        },
        "execution_details": {
            "configuration": configuration,
            "dataset": dataset,
            "model": model_info if model_info else None,
            "stages": stages,
            "errors_and_warnings": errors_and_warnings,
        },
        "performance_metrics": {
            "execution_duration_ms": duration_ms,
            "token_consumption": {
                "input_tokens": token_usage.get("input_tokens") if llm_calls else None,
                "output_tokens": token_usage.get("output_tokens") if llm_calls else None,
                "total_tokens": llm_tokens_total,
            },
            "llm_call_count": len(llm_calls) if llm_calls else None,
            "model_performance": model_performance if model_performance else None,
            "cost_estimate_usd": total_cost_usd,
            "resource_utilization": payload.get("resource_utilization"),
        },
        "langfuse_observability": {
            "trace_id": trace_id or langfuse_trace.get("trace_id"),
            "session_id": langfuse_trace.get("session_id") or session_id,
            "trace_status": langfuse_trace.get("trace_status"),
            "trace_url": langfuse_trace.get("trace_url"),
            "observations": span_hierarchy,
            "llm_calls": llm_calls,
            "models": langfuse_trace.get("metadata", {}).get("models_used") or [],
            "token_usage": token_usage,
            "total_cost_usd": total_cost_usd,
            "errors": langfuse_trace.get("errors") or [],
            "metadata": langfuse_trace.get("metadata") or {},
            "message": langfuse_trace.get("message"),
        },
        "service_results": service_results,
    }

    markdown = _render_markdown(structured, existing_automl_md=_resolve_automl_markdown(automl))
    pdf_bytes = _render_pdf_bytes(structured, markdown)
    return {
        "structured": structured,
        "markdown": markdown,
        "pdf_bytes": pdf_bytes,
    }


def _safe_cell(val: Any) -> str:
    if val is None or val == "":
        return "Not available"
    return str(val).replace("|", "\\|").replace("\n", " ").strip()


def _render_markdown(report: dict[str, Any], *, existing_automl_md: str | None = None) -> str:
    es = report["executive_summary"]
    ed = report["execution_details"]
    pm = report["performance_metrics"]
    lf = report["langfuse_observability"]
    sr = report["service_results"]
    service = es["service_name"]

    lines: list[str] = [
        f"# {report['report_name']}",
        "",
        f"_Generated at {report['generated_at']} · Service: {service} · Execution ID: `{es['execution_id']}`_",
        "",
        "## 1. Executive Summary",
        "",
        "| Field | Value |",
        "|---|---|",
        f"| Service Name | {_safe_cell(service)} |",
        f"| Execution ID | `{_safe_cell(es['execution_id'])}` |",
        f"| Execution Status | **{_safe_cell(es['execution_status'])}** |",
        f"| Start Time | {_safe_cell(es.get('start_time') or 'Not recorded')} |",
        f"| Completion Time | {_safe_cell(es.get('completion_time') or 'Not recorded')} |",
        f"| Total Execution Duration | {_safe_cell(es['total_duration_display'])} |",
        "",
        f"**Outcome:** {es['high_level_outcome']}",
        "",
        "## 2. Execution Details",
        "",
    ]

    ds = ed.get("dataset")
    if isinstance(ds, dict):
        lines += [
            "### Dataset Information",
            "",
            "| Property | Value |",
            "|---|---|",
            f"| Dataset | {_safe_cell(ds.get('name'))} |",
            f"| File | `{_safe_cell(ds.get('original_file_name'))}` |",
            f"| Rows / Columns | {_safe_cell(ds.get('row_count'))} rows × {_safe_cell(ds.get('column_count'))} cols |",
            "",
        ]

    cfg = ed.get("configuration")
    if isinstance(cfg, dict) and cfg:
        lines += ["### Configuration & Parameters", ""]
        for k, v in cfg.items():
            if isinstance(v, list):
                v_str = ", ".join(str(x) for x in v[:20]) or "None"
            else:
                v_str = _safe_cell(v)
            lines.append(f"- **{k}:** {v_str}")
        lines.append("")

    stages = ed.get("stages") or []
    if stages:
        lines += ["### Processing Stages", "", "| Stage | Status | Duration |", "|---|---|---:|"]
        for st in stages:
            if isinstance(st, dict):
                dur = _fmt_duration(st.get("duration_ms")) if st.get("duration_ms") is not None else "Not recorded"
                lines.append(f"| {_safe_cell(st.get('name') or st.get('id'))} | {_safe_cell(st.get('status'))} | {dur} |")
        lines.append("")

    errs = ed.get("errors_and_warnings") or []
    lines += ["### Errors & Warnings", ""]
    if errs:
        lines.extend(f"- {e}" for e in errs)
    else:
        lines.append("- No errors or warnings recorded.")
    lines.append("")

    lines += ["## 3. Performance Metrics", "", "| Metric | Value |", "|---|---|"]
    lines.append(f"| Execution Duration | {_fmt_duration(pm.get('execution_duration_ms'))} |")
    tok = pm.get("token_consumption") or {}
    lines.append(f"| Total Tokens | {_safe_cell(tok.get('total_tokens'))} |")
    lines.append(f"| Input / Output Tokens | {_safe_cell(tok.get('input_tokens'))} / {_safe_cell(tok.get('output_tokens'))} |")
    lines.append(f"| LLM Calls | {_safe_cell(pm.get('llm_call_count'))} |")
    cost = pm.get("cost_estimate_usd")
    lines.append(f"| Estimated LLM Cost (USD) | {f'${cost:.6f}' if isinstance(cost, (int, float)) else 'Not available'} |")
    mp = pm.get("model_performance") or {}
    if mp.get("primary_metric"):
        lines.append(f"| Primary Metric ({mp['primary_metric']}) | Validation: {_safe_cell(mp.get('validation_score'))} · Test: {_safe_cell(mp.get('test_score'))} |")
    lines.append("")

    lines += [
        "## 4. Langfuse Observability",
        "",
        "| Field | Value |",
        "|---|---|",
        f"| Langfuse Trace ID | `{_safe_cell(lf.get('trace_id'))}` |",
        f"| Session ID | `{_safe_cell(lf.get('session_id'))}` |",
        f"| Trace Status | **{_safe_cell(lf.get('trace_status'))}** |",
        f"| Models Observed | {', '.join(lf.get('models') or []) or 'Not available'} |",
        f"| Status Note | {_safe_cell(lf.get('message'))} |",
        "",
    ]

    obs = lf.get("observations") or []
    if obs:
        lines += ["### Span & Observation Hierarchy", "", "| Observation | Type | Model | Latency | Tokens | Status |", "|---|---|---|---:|---:|---|"]
        for o in obs[:40]:
            indent = "  " * min(4, int(o.get("depth") or 0))
            lat = f"{o['latency_ms']:.1f} ms" if isinstance(o.get("latency_ms"), (int, float)) else "—"
            u = (o.get("usage") or {}).get("total_tokens")
            tok_txt = str(u) if u is not None else "—"
            status = o.get("status_message") or o.get("level") or "OK"
            lines.append(f"| {indent}{_safe_cell(o.get('name'))} | {_safe_cell(o.get('type'))} | {_safe_cell(o.get('model') or '—')} | {lat} | {tok_txt} | {_safe_cell(status)} |")
        lines.append("")
    else:
        lines += ["_No Langfuse observations available for this execution._", ""]

    lines += [f"## 5. {service} Results", ""]
    if service.lower() == "automl":
        lines += [
            f"- **Best Model:** {_safe_cell(sr.get('best_model_name'))}",
            f"- **Selected Algorithm:** {_safe_cell(sr.get('selected_algorithm'))}",
            f"- **Critic Verdict:** {_safe_cell(sr.get('critic_verdict'))}",
            f"- **Artifact Reference:** `{_safe_cell(sr.get('artifact_reference'))}`",
            "",
        ]
        comp = sr.get("model_comparison") or []
        if comp:
            lines += ["### Model Comparison", "", "| Model | Algorithm | Selected | Primary Score |", "|---|---|---|---:|"]
            for m in comp:
                sc = m.get("primary_score")
                sc_str = f"{sc:.4f}" if isinstance(sc, (int, float)) else "Not available"
                lines.append(f"| {_safe_cell(m.get('model_name'))} | {_safe_cell(m.get('algorithm'))} | {'Yes' if m.get('is_selected') else 'No'} | {sc_str} |")
            lines.append("")
        eval_m = sr.get("evaluation_metrics") or {}
        if isinstance(eval_m, dict) and eval_m:
            lines += ["### Held-Out Evaluation Metrics", "", "| Metric | Value |", "|---|---:|"]
            for k, v in eval_m.items():
                if isinstance(v, (int, float)) and not isinstance(v, bool):
                    lines.append(f"| {_safe_cell(k)} | {v:.4f} |")
            lines.append("")
    elif service.lower() == "chatbot":
        lines += [
            f"- **Conversation:** {_safe_cell(sr.get('conversation_title'))}",
            f"- **Tool Calls:** {_safe_cell(sr.get('tool_calls_count'))}",
            "",
            "### Prompt",
            "",
            str(sr.get("user_query") or "Not available"),
            "",
            "### Response Summary",
            "",
            str(sr.get("assistant_response") or "Not available"),
            "",
        ]
    else:
        lines.append("```json")
        import json
        lines.append(json.dumps(sr, indent=2, ensure_ascii=False, default=str)[:4000])
        lines.append("```")
        lines.append("")

    if existing_automl_md:
        lines += ["---", "", "## Appendix: AutoML Pipeline Technical Narrative", "", existing_automl_md]

    return "\n".join(lines)


def _render_model_chart(comparison: list[dict[str, Any]], primary_metric: str | None, width: float) -> Drawing | None:
    items = [
        (str(m.get("model_name") or m.get("algorithm") or "Model"), float(m["primary_score"]), bool(m.get("is_selected")))
        for m in comparison
        if isinstance(m.get("primary_score"), (int, float)) and not isinstance(m["primary_score"], bool)
    ]
    if len(items) < 2:
        return None
    top = max(1e-6, max(abs(v) for _, v, _ in items))
    row_h, label_w, pad = 16, 155, 48
    h = 24 + row_h * len(items)
    d = Drawing(width, h)
    d.add(String(0, h - 10, f"Model Comparison ({primary_metric or 'primary metric'})", fontName="Helvetica-Bold", fontSize=8, fillColor=NAVY))
    bar_w = max(40.0, width - label_w - pad)
    for idx, (name, val, selected) in enumerate(items[:10]):
        y = h - 24 - (idx + 1) * row_h + 4
        d.add(String(0, y + 2, name[:26], fontName="Helvetica-Bold" if selected else "Helvetica", fontSize=7.2, fillColor=INK))
        d.add(Rect(label_w, y, bar_w, 8, fillColor=PALE, strokeColor=BORDER, strokeWidth=0.3))
        fill_w = max(2.0, bar_w * min(1.0, max(0.0, val / top))) if val >= 0 else 2.0
        d.add(Rect(label_w, y, fill_w, 8, fillColor=PRIMARY if selected else ACCENT, strokeColor=None))
        d.add(String(label_w + bar_w + 5, y + 1.5, f"{val:.4f}", fontName="Helvetica-Bold", fontSize=7, fillColor=NAVY))
    return d


def _execution_footer(service_name: str):
    def _draw(canvas, doc):
        canvas.saveState()
        w, _ = doc.pagesize
        canvas.setStrokeColor(BORDER)
        canvas.setLineWidth(0.55)
        canvas.line(18 * mm, 14 * mm, w - 18 * mm, 14 * mm)
        canvas.setFont("Helvetica-Bold", 6.8)
        canvas.setFillColor(PRIMARY)
        canvas.drawString(18 * mm, 9 * mm, "PIPEMIND")
        canvas.setFont("Helvetica", 6.8)
        canvas.setFillColor(MUTED)
        canvas.drawString(39 * mm, 9 * mm, f"/  {service_name.upper()} EXECUTION REPORT")
        canvas.drawRightString(w - 18 * mm, 9 * mm, f"Page {doc.page}")
        canvas.restoreState()
    return _draw


def _render_pdf_bytes(structured: dict[str, Any], markdown: str) -> bytes:
    es = structured["executive_summary"]
    lf = structured["langfuse_observability"]
    sr = structured["service_results"]
    service = str(es["service_name"])
    width = A4[0] - 36 * mm

    story: list[Any] = [
        Paragraph(f"PIPEMIND  /  {escape(service.upper())} EXECUTION REPORT", ST["eyebrow"]),
        Paragraph(_inline(structured["report_name"]), ST["cover"]),
        Paragraph(
            f"Execution ID: {escape(str(es['execution_id']))}  ·  Generated: {escape(str(structured['generated_at']))}",
            ST["subtitle"],
        ),
        HRFlowable(width="100%", thickness=1.4, color=PRIMARY, spaceBefore=1, spaceAfter=10),
    ]

    status_str = str(es["execution_status"])
    status_bg = GREEN_BG if status_str.lower() == "completed" else (RED_BG if status_str.lower() == "failed" else AMBER_BG)
    kpi_cards = [
        ("EXECUTION STATUS", status_str, f"Service: {service}", status_bg),
        ("DURATION", str(es["total_duration_display"]), "Wall-clock execution", SOFT_BEIGE),
        ("LANGFUSE TRACE", str(lf.get("trace_status") or "unavailable").upper(), str(lf.get("trace_id") or "No trace ID")[:18], PALE),
    ]
    cells = []
    for label, val, sub, bg in kpi_cards:
        cells.append(Table(
            [
                [Paragraph(escape(label), ParagraphStyle("kL", parent=ST["small"], fontName="Helvetica-Bold"))],
                [Paragraph(escape(val), ParagraphStyle("kV", parent=ST["body"], fontName="Helvetica-Bold", fontSize=11, leading=14, textColor=DARK_BROWN))],
                [Paragraph(escape(sub), ST["small"])],
            ],
            colWidths=[width / 3 - 5],
            style=TableStyle([
                ("BACKGROUND", (0, 0), (-1, -1), bg),
                ("BOX", (0, 0), (-1, -1), 0.55, BORDER),
                ("LEFTPADDING", (0, 0), (-1, -1), 8),
                ("RIGHTPADDING", (0, 0), (-1, -1), 8),
                ("TOPPADDING", (0, 0), (-1, -1), 5),
                ("BOTTOMPADDING", (0, 0), (-1, -1), 5),
            ]),
        ))
    kpi_row = Table([cells], colWidths=[width / 3] * 3)
    kpi_row.setStyle(TableStyle([("VALIGN", (0, 0), (-1, -1), "TOP"), ("LEFTPADDING", (0, 0), (-1, -1), 0), ("RIGHTPADDING", (0, 0), (-1, -1), 5)]))
    story += [kpi_row, Spacer(1, 9)]

    if service.lower() == "automl":
        chart = _render_model_chart(sr.get("model_comparison") or [], sr.get("primary_metric"), width)
        if chart is not None:
            story += [KeepTogether([chart]), Spacer(1, 8)]

    body_story = markdown_to_story(markdown, width, design_plan={"components": {"cover": False, "kpi_cards": False, "executive_summary": False}})
    story.extend(body_story)

    with tempfile.TemporaryDirectory(prefix="pipemind_exec_pdf_") as tmp:
        pdf_path = Path(tmp) / "execution_report.pdf"
        doc = SimpleDocTemplate(
            str(pdf_path),
            pagesize=A4,
            leftMargin=18 * mm,
            rightMargin=18 * mm,
            topMargin=16 * mm,
            bottomMargin=21 * mm,
            title=structured["report_name"],
            author="PipeMind",
        )
        doc.build(story, onFirstPage=_execution_footer(service), onLaterPages=_execution_footer(service))
        return pdf_path.read_bytes()
