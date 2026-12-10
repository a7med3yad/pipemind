"""Contract and security tests for PipeMind's FastAPI HTTP service (services/api_server.py)."""
from __future__ import annotations

import json

from fastapi.testclient import TestClient

from config import settings as settings_mod
from services import api_server

SAMPLE_CSV = (
    b"order_date,region,amount,qty\n"
    b"2025-01-05,Cairo,100.0,2\n"
    b"2025-02-06,Giza,150.0,3\n"
    b"2025-03-07,Cairo,200.0,4\n"
    b"2025-04-08,Alexandria,250.0,5\n"
    b"2025-05-09,Cairo,9000.0,6\n"
    b"2025-05-09,Cairo,9000.0,6\n"
)


def _client(monkeypatch, *, api_key: str | None = None) -> TestClient:
    cfg = settings_mod.settings
    new_ai = settings_mod.AiServiceConfig(host="127.0.0.1", port=8001, api_key=api_key)
    patched = cfg.__class__(**{**cfg.__dict__, "ai_service": new_ai})
    monkeypatch.setattr(api_server, "settings", patched)
    return TestClient(api_server.app)


def test_health_and_readiness_endpoints(monkeypatch):
    client = _client(monkeypatch)
    r1 = client.get("/health")
    assert r1.status_code == 200
    assert r1.json()["status"] == "healthy"
    assert "X-Correlation-Id" in r1.headers

    r2 = client.get("/health/ready")
    assert r2.status_code == 200
    assert r2.json()["status"] == "ready"


def test_internal_key_enforced_when_configured(monkeypatch):
    client = _client(monkeypatch, api_key="secret-key-123")
    r_unauth = client.post("/api/v1/profile", files={"file": ("data.csv", SAMPLE_CSV, "text/csv")})
    assert r_unauth.status_code == 401

    r_bad = client.post(
        "/api/v1/profile",
        headers={"X-Internal-Key": "wrong"},
        files={"file": ("data.csv", SAMPLE_CSV, "text/csv")},
    )
    assert r_bad.status_code == 401

    r_ok = client.post(
        "/api/v1/profile",
        headers={"X-Internal-Key": "secret-key-123"},
        files={"file": ("data.csv", SAMPLE_CSV, "text/csv")},
    )
    assert r_ok.status_code == 200
    body = r_ok.json()
    assert body["row_count"] == 6
    assert body["duplicate_rows"] == 1
    assert body["columns"]["amount"]["type"] == "numeric"


def test_quality_metrics_anomalies_cleaning_forecast_and_pdf(monkeypatch):
    client = _client(monkeypatch)

    q = client.post("/api/v1/quality", files={"file": ("data.csv", SAMPLE_CSV, "text/csv")})
    assert q.status_code == 200
    assert 0 <= q.json()["score"] <= 100
    assert any("duplicate" in i["issue"].lower() for i in q.json()["issues"])

    m = client.post(
        "/api/v1/metrics",
        files={"file": ("data.csv", SAMPLE_CSV, "text/csv")},
        data={
            "request_str": json.dumps({
                "metric_types": ["numeric_summary", "group_aggregation", "group_counts"],
                "group_by": "region",
                "value_columns": ["amount"],
                "top_n": 5,
            })
        },
    )
    assert m.status_code == 200
    mj = m.json()
    assert "amount" in mj["numeric_summary"]
    assert "Cairo" in mj["group_aggregation"]["amount"]["labels"]
    assert "Cairo" in mj["group_counts"]["labels"]

    a = client.post(
        "/api/v1/anomalies",
        files={"file": ("data.csv", SAMPLE_CSV, "text/csv")},
        data={"request_str": json.dumps({"columns": ["amount"], "method": "iqr", "threshold": 1.5})},
    )
    assert a.status_code == 200
    assert "total_anomalies" in a.json()

    f = client.post(
        "/api/v1/forecast",
        files={"file": ("data.csv", SAMPLE_CSV, "text/csv")},
        data={
            "request_str": json.dumps({
                "date_column": "order_date",
                "target_column": "amount",
                "horizon_months": 3,
                "aggregation": "sum",
            })
        },
    )
    assert f.status_code == 200
    fj = f.json()
    assert len(fj["forecast"]) == 3
    assert fj["selected_model"] in {"linear_trend", "naive_last", "damped_trend"}

    cp = client.post(
        "/api/v1/cleaning/preview",
        files={"file": ("data.csv", SAMPLE_CSV, "text/csv")},
        data={"request_str": json.dumps({"operations": [{"operation": "remove_duplicates", "params": {}}]})},
    )
    assert cp.status_code == 200
    assert cp.json()["rows_removed"] == 1

    ce = client.post(
        "/api/v1/cleaning/execute",
        files={"file": ("data.csv", SAMPLE_CSV, "text/csv")},
        data={"request_str": json.dumps({"operations": [{"operation": "remove_duplicates", "params": {}}]})},
    )
    assert ce.status_code == 200
    assert b"text/csv" in ce.headers["content-type"].encode()
    assert len(ce.content.decode().strip().splitlines()) == 6

    pdf = client.post("/api/v1/reports/pdf", json={"html": "<h1>Sales Report</h1><p>Revenue is up.</p>"})
    assert pdf.status_code == 200
    assert pdf.headers["content-type"] == "application/pdf"
    assert pdf.content.startswith(b"%PDF")


def test_ai_analyze_and_chat_deterministic_without_llm(monkeypatch):
    client = _client(monkeypatch)
    r1 = client.post(
        "/api/v1/ai/analyze",
        json={"question": "Summarize rows", "dataset_name": "sales", "row_count": 6, "column_count": 4},
    )
    assert r1.status_code == 200
    assert "answer" in r1.json()

    r2 = client.post(
        "/api/v1/ai/chat",
        json={"messages": [{"role": "user", "content": "How many rows?"}], "dataset_context": {"row_count": 6}},
    )
    assert r2.status_code == 200
    assert isinstance(r2.json()["response"], str)


def test_automl_path_traversal_and_missing_thread(monkeypatch):
    client = _client(monkeypatch)
    r_bad = client.get("/api/v1/automl/experiments/..%2F..%2Fetc/status")
    assert r_bad.status_code in {400, 404}

    r_missing = client.get("/api/v1/automl/experiments/nonexistent-thread-xyz/status")
    assert r_missing.status_code == 404
