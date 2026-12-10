"""Grounded AI Q&A and analytical report PDF rendering for TheAnalyst.API."""
from __future__ import annotations

import html as html_lib
import json
import logging
from pathlib import Path
import re
import tempfile
from typing import Any

from agents.reporting.md_to_pdf import md_to_pdf
from config.settings import settings
from services.llm.factory import create_chat_model

log = logging.getLogger(__name__)


def _pick_llm():
    for cfg in (settings.reporting_llm, settings.assessment_llm, settings.planning_llm):
        if cfg.provider and cfg.model:
            p = settings.get_provider_config(cfg.provider)
            if p.api_key:
                return create_chat_model(cfg, settings, max_tokens=1500)
    return None


def _build_evidence_summary(context: dict[str, Any]) -> tuple[str, list[str]]:
    lines: list[str] = []
    citations: list[str] = []

    ds_name = context.get("dataset_name") or "dataset"
    rows = context.get("row_count")
    cols = context.get("column_count")
    if rows is not None or cols is not None:
        lines.append(f"Dataset '{ds_name}': {rows} rows, {cols} columns.")
        citations.append("dataset_metadata")

    profile = context.get("profile_data") or context.get("profile")
    if isinstance(profile, dict) and isinstance(profile.get("columns"), dict):
        col_items = []
        for cname, cdata in list(profile["columns"].items())[:25]:
            ctype = cdata.get("type", "unknown")
            miss = cdata.get("missing_count", 0)
            mean = cdata.get("mean")
            detail = f"{cname} ({ctype}, missing={miss}"
            if mean is not None:
                detail += f", mean={mean:.4g}"
            detail += ")"
            col_items.append(detail)
        lines.append("Columns: " + "; ".join(col_items))
        citations.append("dataset_profile")

    quality = context.get("quality_data") or context.get("quality")
    if isinstance(quality, dict):
        score = quality.get("score")
        issues = quality.get("issues") or []
        lines.append(f"Quality score: {score}/100 ({len(issues)} issue(s)).")
        for issue in issues[:8]:
            if isinstance(issue, dict):
                lines.append(f"  - [{issue.get('severity', 'info')}] {issue.get('column') or 'dataset'}: {issue.get('issue')}")
        citations.append("quality_report")

    metrics = context.get("metrics_results") or context.get("metrics")
    if isinstance(metrics, dict) and metrics:
        lines.append("Computed metrics JSON: " + json.dumps(metrics, ensure_ascii=False)[:3500])
        citations.append("metrics_results")

    anomalies = context.get("anomalies")
    if isinstance(anomalies, dict) and anomalies:
        lines.append("Detected anomalies JSON: " + json.dumps(anomalies, ensure_ascii=False)[:1500])
        citations.append("anomaly_report")

    return "\n".join(lines) if lines else "No stored dataset evidence is currently available.", citations


def answer_analysis(context: dict[str, Any]) -> dict[str, Any]:
    """Answer an analytical question grounded strictly in stored evidence."""
    question = str(context.get("question") or "Summarize the dataset findings.").strip()
    evidence, citations = _build_evidence_summary(context)

    try:
        llm = _pick_llm()
    except Exception as exc:
        log.warning("LLM selection failed in answer_analysis: %s", exc)
        llm = None

    if llm is not None:
        try:
            prompt = (
                "You are a concise, factual data analyst for PipeMind.\n"
                "Answer ONLY from the provided dataset evidence below. Do NOT invent metrics, percentages, "
                "or correlations not present in the evidence.\n\n"
                f"Evidence:\n{evidence}\n\n"
                f"Question: {question}"
            )
            msg = llm.invoke(prompt)
            content = str(getattr(msg, "content", msg) or "").strip()
            if content:
                return {"answer": content, "citations": citations, "is_partial": False}
        except Exception as exc:
            log.warning("LLM invocation failed in answer_analysis; returning deterministic summary: %s", exc)

    answer = (
        f"Deterministic evidence summary for '{question}':\n\n{evidence}"
        "\n\n(Configure an LLM provider key in .env for natural-language narrative synthesis.)"
    )
    return {"answer": answer, "citations": citations, "is_partial": True}


def answer_chat(payload: dict[str, Any]) -> dict[str, Any]:
    """Handle /api/v1/ai/chat payload returning {'response': str} matching AiServiceClient.ReadAnswer."""
    messages = payload.get("messages") or []
    ds_ctx = payload.get("dataset_context") or {}
    last_user = ""
    for m in reversed(messages):
        if isinstance(m, dict) and str(m.get("role", "")).lower() == "user":
            last_user = str(m.get("content") or "").strip()
            break

    evidence, _ = _build_evidence_summary(ds_ctx if isinstance(ds_ctx, dict) else {})
    try:
        llm = _pick_llm()
    except Exception as exc:
        log.warning("LLM selection failed in answer_chat: %s", exc)
        llm = None

    if llm is not None:
        try:
            prompt = (
                "You are PipeMind Copilot. Answer accurately using only the dataset evidence provided.\n"
                "If a figure is unavailable, state that it has not been computed.\n\n"
                f"Dataset context:\n{evidence}\n\n"
                f"User question: {last_user or 'Summarize this dataset.'}"
            )
            msg = llm.invoke(prompt)
            content = str(getattr(msg, "content", msg) or "").strip()
            if content:
                return {"response": content}
        except Exception as exc:
            log.warning("LLM invocation failed in answer_chat: %s", exc)

    return {
        "response": (
            f"Based on stored dataset evidence:\n\n{evidence}\n\n"
            "Note: Configure an LLM API key to enable conversational synthesis."
        )
    }


def render_html_to_pdf_bytes(html: str) -> bytes:
    """Convert HTML analytical report to real PDF bytes via ReportLab."""
    text = html or ""
    text = re.sub(r"<style[^>]*>.*?</style>", "", text, flags=re.I | re.S)
    text = re.sub(r"<script[^>]*>.*?</script>", "", text, flags=re.I | re.S)
    text = re.sub(r"<h1[^>]*>(.*?)</h1>", r"\n# \1\n", text, flags=re.I | re.S)
    text = re.sub(r"<h2[^>]*>(.*?)</h2>", r"\n## \1\n", text, flags=re.I | re.S)
    text = re.sub(r"<h3[^>]*>(.*?)</h3>", r"\n### \1\n", text, flags=re.I | re.S)
    text = re.sub(r"<li[^>]*>(.*?)</li>", r"\n- \1", text, flags=re.I | re.S)
    text = re.sub(r"<(p|div|br|tr)[^>]*>", "\n", text, flags=re.I)
    text = re.sub(r"<t[dh][^>]*>", " | ", text, flags=re.I)
    text = re.sub(r"<[^>]+>", "", text)
    markdown = html_lib.unescape(text)
    markdown = re.sub(r"\n{3,}", "\n\n", markdown).strip() or "# PipeMind Analytical Report\n\nEmpty report."

    with tempfile.TemporaryDirectory(prefix="pipemind_pdf_") as tmp:
        out_path = Path(tmp) / "report.pdf"
        md_to_pdf(markdown, str(out_path))
        return out_path.read_bytes()
