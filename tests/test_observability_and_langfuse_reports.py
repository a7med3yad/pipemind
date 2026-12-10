"""Tests for Langfuse observability, trace retrieval, and unified ML execution report generation."""
from __future__ import annotations

import base64
from datetime import datetime, timezone
import json
from types import SimpleNamespace

from fastapi.testclient import TestClient

from agents.reporting.execution_report_service import build_execution_report
from config import settings as settings_mod
from services import api_server
from services.analytics import llm_qa
from services.tracking import tracing


def _client(monkeypatch, *, api_key: str | None = None) -> TestClient:
    cfg = settings_mod.settings
    new_ai = settings_mod.AiServiceConfig(host="127.0.0.1", port=8001, api_key=api_key)
    patched = cfg.__class__(**{**cfg.__dict__, "ai_service": new_ai})
    monkeypatch.setattr(api_server, "settings", patched)
    return TestClient(api_server.app)


def test_langfuse_status_never_exposes_secrets(monkeypatch):
    monkeypatch.setenv("LANGFUSE_PUBLIC_KEY", "pk-lf-secret-public-123")
    monkeypatch.setenv("LANGFUSE_SECRET_KEY", "sk-lf-super-secret-456")
    monkeypatch.setenv("LANGFUSE_BASE_URL", "https://cloud.langfuse.com")

    class _FakeClient:
        def auth_check(self):
            return True

    import langfuse
    monkeypatch.setattr(langfuse, "get_client", lambda: _FakeClient())

    client = _client(monkeypatch)
    resp = client.get("/api/v1/observability/langfuse/status")
    assert resp.status_code == 200
    body = resp.json()
    assert body["configured"] is True
    assert body["reachable"] is True
    assert body["status"] == "healthy"
    assert "pk-lf-" not in json.dumps(body)
    assert "sk-lf-" not in json.dumps(body)


def test_langfuse_trace_retrieval_success_delayed_and_unavailable(monkeypatch):
    monkeypatch.setenv("LANGFUSE_PUBLIC_KEY", "pk-lf-test")
    monkeypatch.setenv("LANGFUSE_SECRET_KEY", "sk-lf-test")

    obs_item = SimpleNamespace(
        id="obs-1",
        parent_observation_id=None,
        name="assessment",
        type="GENERATION",
        level="DEFAULT",
        status_message=None,
        model="gpt-4o-mini",
        latency=0.42,
        usage_details={"input": 120, "output": 45, "total": 165},
        total_cost=0.00025,
        start_time=datetime(2026, 12, 10, 10, 0, 0, tzinfo=timezone.utc),
        end_time=datetime(2026, 12, 10, 10, 0, 1, tzinfo=timezone.utc),
        metadata={"api_key": "sk-secret-should-redact"},
        session_id="thr-123",
        tags=["automl"],
        trace_name="pipemind-automl",
    )

    class _HealthyLangfuse:
        def iter_observation_pages(self, **kwargs):
            yield SimpleNamespace(data=[obs_item])

        def get_trace_url(self, *, trace_id: str | None = None):
            return f"https://cloud.langfuse.com/project/p1/traces/{trace_id}"

    import langfuse
    monkeypatch.setattr(langfuse, "get_client", lambda: _HealthyLangfuse())

    client = _client(monkeypatch)
    r_ok = client.get("/api/v1/observability/langfuse/traces/trace-abc-123?session_id=thr-123")
    assert r_ok.status_code == 200
    data = r_ok.json()
    assert data["trace_status"] == "available"
    assert data["token_usage"]["total_tokens"] == 165
    assert data["llm_calls"][0]["model"] == "gpt-4o-mini"
    assert data["observations"][0]["metadata"]["api_key"] == "<redacted>"

    # Delayed / missing trace
    class _EmptyLangfuse:
        def iter_observation_pages(self, **kwargs):
            return iter([])

    monkeypatch.setattr(langfuse, "get_client", lambda: _EmptyLangfuse())
    r_delay = client.get("/api/v1/observability/langfuse/traces/trace-missing")
    assert r_delay.status_code == 200
    assert r_delay.json()["trace_status"] == "not_found"

    # Temporarily unavailable Langfuse
    def _boom():
        raise RuntimeError("Langfuse 503 Service Unavailable")

    monkeypatch.setattr(langfuse, "get_client", _boom)
    r_down = client.get("/api/v1/observability/langfuse/traces/trace-abc-123")
    assert r_down.status_code == 200
    assert r_down.json()["trace_status"] == "unavailable"


def test_execution_report_generation_automl_and_chatbot_and_langfuse_fallback(monkeypatch):
    monkeypatch.delenv("LANGFUSE_PUBLIC_KEY", raising=False)
    monkeypatch.delenv("LANGFUSE_SECRET_KEY", raising=False)

    client = _client(monkeypatch)
    automl_payload = {
        "report_name": "Customer Churn Prediction — AutoML Execution Report",
        "service_type": "AutoML",
        "execution_id": "exp-churn-01",
        "execution_status": "Completed",
        "started_at": "2026-12-10T10:00:00Z",
        "completed_at": "2026-12-10T10:02:30Z",
        "langfuse_trace_id": tracing.compute_trace_id("exp-churn-01"),
        "langfuse_session_id": "thr-churn-01",
        "dataset": {
            "name": "Churn Dataset",
            "original_file_name": "churn.csv",
            "row_count": 5000,
            "column_count": 14,
        },
        "automl": {
            "task_type": "classification",
            "target_column": "churned",
            "primary_metric": "f1",
            "results": {
                "best_model_id": "m1",
                "best_model_name": "GradientBoostingClassifier",
                "primary_metric": "f1",
                "best_metric_value": 0.912,
                "best_test_metric_value": 0.905,
                "critic_verdict": "accept",
                "models": [
                    {"model_id": "m1", "model_name": "GradientBoostingClassifier", "algorithm": "gradient_boosting", "metrics": {"f1": 0.905, "accuracy": 0.92}},
                    {"model_id": "m2", "model_name": "LogisticRegression", "algorithm": "logistic_regression", "metrics": {"f1": 0.841, "accuracy": 0.86}},
                ],
            },
        },
    }

    resp = client.post("/api/v1/reports/execution/render", json=automl_payload)
    assert resp.status_code == 200
    body = resp.json()
    structured = body["structured"]
    assert structured["executive_summary"]["service_name"] == "AutoML"
    assert structured["executive_summary"]["total_duration_ms"] == 150000
    assert structured["langfuse_observability"]["trace_status"] == "not_configured"
    assert structured["service_results"]["best_model_name"] == "GradientBoostingClassifier"
    assert "GradientBoostingClassifier" in body["markdown"]
    pdf_bytes = base64.b64decode(body["pdf_base64"])
    assert pdf_bytes.startswith(b"%PDF-")
    assert len(pdf_bytes) > 1500

    # Chatbot report rendering
    chat_rendered = build_execution_report({
        "report_name": "Revenue Insights Q&A — Chatbot Execution Report",
        "service_type": "Chatbot",
        "execution_id": "run-chat-01",
        "execution_status": "Completed",
        "langfuse_trace_id": tracing.compute_trace_id("run-chat-01"),
        "chatbot": {
            "conversation_title": "Revenue Insights Q&A",
            "user_query": "What is the total revenue?",
            "assistant_response": "Total revenue is $125,400 across 4 regions.",
            "tool_executions": [{"tool_name": "dataset_evidence_lookup", "status": "Completed", "duration_ms": 14}],
        },
    })
    assert chat_rendered["structured"]["service_results"]["tool_calls_count"] == 1
    assert "What is the total revenue?" in chat_rendered["markdown"]
    assert chat_rendered["pdf_bytes"].startswith(b"%PDF-")


def test_chatbot_endpoint_returns_deterministic_trace_metadata(monkeypatch):
    monkeypatch.setattr(llm_qa, "_pick_llm", lambda: None)
    client = _client(monkeypatch)
    r = client.post(
        "/api/v1/ai/chat",
        json={
            "execution_id": "chat-exec-99",
            "session_id": "conv-99",
            "messages": [{"role": "user", "content": "Summarize dataset"}],
            "dataset_context": {"row_count": 10},
        },
    )
    assert r.status_code == 200
    body = r.json()
    assert body["trace_id"] == tracing.compute_trace_id("chat-exec-99")
    assert body["session_id"] == "conv-99"


def test_execution_report_preserves_automl_markdown_and_pdf_fallback_notes(tmp_path, monkeypatch):
    from config import get_settings

    monkeypatch.setenv("REPORTS_DIR", str(tmp_path))
    get_settings.cache_clear()
    try:
        md_file = tmp_path / "run-123_report.md"
        md_file.write_text("## Optimization history\n\nCandidate attempts: 3\n\n## 6. Reproducibility\n\nSession id: thr-test\n", encoding="utf-8")

        rendered = build_execution_report({
            "report_name": "Fallback Narrative — AutoML Execution Report",
            "service_type": "AutoML",
            "execution_id": "exec-fallback-1",
            "execution_status": "Completed",
            "langfuse_trace": {
                "trace_status": "ok",
                "trace_id": "7dba4b60917e71b9d7bce2e1e273a484",
                "session_id": "thr-045e19971451",
                "observations": [
                    {"id": "o1", "parent_id": None, "name": "pdf_report_planning", "type": "generation", "level": "ERROR", "status_message": "429 Rate limit exceeded"},
                ],
                "llm_calls": [],
                "token_usage": {},
                "errors": [{"id": "o1", "name": "pdf_report_planning", "message": "429 Rate limit exceeded"}],
                "metadata": {},
            },
            "automl": {
                "task_type": "classification",
                "target_column": "target",
                "report": {
                    "status": "completed",
                    "markdown_path": str(md_file),
                    "pdf_status": "fallback",
                    "pdf_method": "fallback",
                    "fallback_reason": "LLM_UNAVAILABLE: RateLimitError 429",
                },
                "results": {
                    "primary_metric": "accuracy",
                    "best_model_id": "model_001",
                    "best_model_name": "model_001",
                    "best_metric_value": 0.9333,
                    "best_test_metric_value": 0.9333,
                    "critic_verdict": "accept",
                    "models": [{"model_id": "model_001", "model_name": "model_001", "algorithm": "logistic_regression", "metrics": {"accuracy": 0.9333}}],
                },
            },
        })
        structured = rendered["structured"]
        assert structured["service_results"]["pdf_generation"]["method"] == "fallback"
        assert any("RateLimitError 429" in e for e in structured["execution_details"]["errors_and_warnings"])
        assert "## Appendix: AutoML Pipeline Technical Narrative" in rendered["markdown"]
        assert "Candidate attempts: 3" in rendered["markdown"]
        assert rendered["pdf_bytes"].startswith(b"%PDF-")
    finally:
        get_settings.cache_clear()
