"""Tests for 7-stage AutoML workflow clarity, live progress, and brown-and-beige PDF reporting."""
from __future__ import annotations

import json
import sqlite3
from pathlib import Path
from types import SimpleNamespace

import pytest
from langgraph.checkpoint.sqlite import SqliteSaver

from agents.reporting.md_to_pdf import (
    ACCENT,
    CREAM,
    DARK_BROWN,
    INK,
    PRIMARY,
    SOFT_BEIGE,
    md_to_pdf,
)
from agents.reporting.pdf_agent import pdf_text, validate_pdf
from agents.reporting.pdf_report_service import PDFReportService
from agents.reporting.report_agent import ReportingAgent
from agents.reporting.report_generator import ReportGenerator
from config import settings as settings_mod
from core.graph.main_graph import PipeMindRun, build_main_graph
from core.graph.progress import (
    STAGE_DEFINITIONS,
    build_workflow_view,
    read_live_progress,
)
from services import automl_service
from tests.test_workflow_offline import _make_fake_deps


SAMPLE_REPORT_MD = """# PipeMind experiment report - session thr-sample-1

_Generated at 2026-12-10T10:00:00+00:00._

## 1. Outcome

- **Workflow status:** `completed`
- **Experiments run:** 1
- **Critic-reviewed iterations:** 1
- **Final Critic verdict:** `accept`

## 2. Objective and dataset

- **User objective:** Classify Iris species
- **Task type:** classification
- **Target:** Species
- **Dataset:** examples/Iris.csv - 150 rows, 6 columns
- **Data hash:** `abc123def456`

## 3. Experiments overview

| Experiment | Plan version | Models | Execution | Primary metric | Best model | Critic |
|---|---|---|---|---|---|---|
| exp-001 | 1 | LogisticRegression | completed | f1 | logistic_regression (0.9667) | `accept` |

## 4. Experiment details

### exp-001 — Plan version 1

**Results**

| Model | Status | f1 | accuracy | Error |
|---|---|---|---|---|
| **logistic_regression** (best) | success | **0.9667** | 0.9667 | - |

## 5. Final model

- **Model:** logistic_regression
- **Best model:** logistic_regression (f1 = 0.9667)

## 6. Reproducibility

- Data hash: `abc123def456`
- Session id: `thr-sample-1`

## 7. Limitations

- Evaluated on Iris sample split.
"""


def test_reporting_files_and_brown_beige_tokens(tmp_path):
    assert Path("agents/reporting/md_to_pdf.py").is_file()
    skill_path = Path("agents/reporting/skills/pdf/SKILL.md")
    assert skill_path.is_file()
    skill_text = skill_path.read_text(encoding="utf-8")
    for hex_code in ("#482B19", "#684126", "#8B6245", "#F1E8E0", "#FAF7F4", "#34271F"):
        assert hex_code in skill_text

    assert DARK_BROWN.hexval().upper().endswith("482B19")
    assert PRIMARY.hexval().upper().endswith("684126")
    assert ACCENT.hexval().upper().endswith("8B6245")
    assert SOFT_BEIGE.hexval().upper().endswith("F1E8E0")
    assert CREAM.hexval().upper().endswith("FAF7F4")
    assert INK.hexval().upper().endswith("34271F")

    portrait_pdf = tmp_path / "portrait.pdf"
    md_to_pdf(SAMPLE_REPORT_MD, str(portrait_pdf))
    assert portrait_pdf.is_file()
    assert validate_pdf(str(portrait_pdf), SAMPLE_REPORT_MD) is None

    landscape_pdf = tmp_path / "landscape.pdf"
    md_to_pdf(SAMPLE_REPORT_MD, str(landscape_pdf), design_plan={"page_orientation": "landscape"})
    assert landscape_pdf.is_file()
    assert "0.9667" in pdf_text(str(landscape_pdf))


def test_pdf_service_adaptive_plan_fallback_and_failure_isolation(tmp_path, monkeypatch):
    # 1. Valid adaptive JSON design plan succeeds and writes sidecar JSONs.
    def good_llm(_sys: str, _usr: str) -> str:
        return json.dumps({
            "report_type": "single_experiment",
            "executive_summary": "1 experiment reached Critic verdict accept; logistic_regression achieved 0.9667.",
            "visual_priority": ["final_model", "experiment_comparison"],
            "components": {
                "cover": True,
                "executive_summary": True,
                "kpi_cards": True,
                "experiment_comparison": True,
                "experiment_details": True,
                "final_model": True,
                "reproducibility": True,
                "limitations": True,
            },
            "kpi_labels": ["EXPERIMENTS RUN", "FINAL CRITIC VERDICT", "FINAL MODEL"],
            "comparison_style": "table",
            "page_orientation": "portrait",
            "warnings": [],
            "design_rationale": ["Single accepted experiment with concise table fits portrait A4."],
        })

    svc_ok = PDFReportService(llm_call=good_llm, mode="auto")
    res_ok = svc_ok.render_with_result(SAMPLE_REPORT_MD, tmp_path / "ok.pdf")
    assert res_ok["status"] == "success"
    assert res_ok["method"] == "agent_planned"
    assert Path(res_ok["pdf"]).is_file()
    assert Path(res_ok["design_plan_path"]).is_file()
    assert Path(res_ok["analysis_path"]).is_file()

    # 2. Failing AI planner falls back cleanly to deterministic md_to_pdf.
    def broken_llm(_sys: str, _usr: str) -> str:
        raise RuntimeError("LLM quota exceeded")

    svc_fb = PDFReportService(llm_call=broken_llm, mode="auto")
    res_fb = svc_fb.render_with_result(SAMPLE_REPORT_MD, tmp_path / "fb.pdf")
    assert res_fb["status"] == "success"
    assert res_fb["method"] == "fallback"
    assert Path(res_fb["pdf"]).is_file()

    # 3. Renderer failure preserves Markdown inside ReportingAgent and records pdf_error cleanly.
    import agents.reporting.pdf_report_service as prs

    monkeypatch.setattr(prs, "md_to_pdf", lambda *_a, **_kw: (_ for _ in ()).throw(RuntimeError("ReportLab crash")))

    class _SimpleGen:
        def generate(self, **_kw):
            return SAMPLE_REPORT_MD

    agent = ReportingAgent(_SimpleGen(), PDFReportService(mode="template"), output_dir=tmp_path / "reports")
    out = agent.run(
        approved_model={"model_id": "m1"},
        tracking_records=[],
        registry_records=[],
        report_context={"run_id": "run-failpdf"},
    )
    assert out["status"] == "partial"
    assert out["markdown_exists"] is True
    assert Path(out["markdown_path"]).is_file()
    assert out["pdf_exists"] is False
    assert out["pdf_path"] is None
    assert out["pdf_status"] == "failed"
    assert "ReportLab crash" in out["pdf_error"]


def test_workflow_7_stages_snapshot_refresh_and_reporting_isolation(tmp_path, monkeypatch):
    out_dir = tmp_path / "outputs"
    reports_dir = out_dir / "reports"
    tracking_dir = tmp_path / "tracking"
    patched_settings = settings_mod.settings.__class__(
        **{
            **settings_mod.settings.__dict__,
            "output_dir": out_dir,
            "reports_dir": reports_dir,
            "tracking_dir": tracking_dir,
        }
    )
    monkeypatch.setattr(automl_service, "settings", patched_settings)

    deps = _make_fake_deps(tmp_path)
    out_dir.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(out_dir / "checkpoints.sqlite", check_same_thread=False)
    saver = SqliteSaver(conn)
    thread_id = "thr-clarity-001"
    try:
        graph = build_main_graph(deps, saver)
        run = PipeMindRun(graph, thread_id)
        run.start(
            run_id="run-c1",
            session_id=thread_id,
            experiment_id="exp-clarity-001",
            csv_path=str(Path("examples/Iris.csv").resolve()),
            objective="Classify Iris species",
        )

        # Stage 1 completed; Stage 2 waiting for clarification (not completed!)
        snap1 = automl_service.get_experiment_snapshot(thread_id)
        assert snap1["stage"] == "AwaitingApproval"
        wf1 = snap1["workflow"]
        assert [s["name"] for s in wf1["stages"]] == [d["name"] for d in STAGE_DEFINITIONS]
        st1 = {s["id"]: s for s in wf1["stages"]}
        assert st1["dataset_profiling"]["status"] == "completed"
        assert st1["assessment_approval"]["status"] == "waiting_approval"
        assert st1["planning"]["status"] == "pending"
        assert st1["reports_artifacts"]["status"] == "pending"
        assert wf1["waiting_for_input"] is True

        # Answer clarification -> Stage 2 waiting for target approval
        run.resume(["Species"])
        snap2 = automl_service.get_experiment_snapshot(thread_id)
        assert snap2["pending_interrupt"]["kind"] == "assessment_approval"
        assert snap2["workflow"]["stages"][1]["status"] == "waiting_approval"

        # Approve target -> runs planning, model execution, critic, final evaluation -> stops at final_approval
        run.resume({"approved": True})
        while (p := run.pending()) is not None and p["kind"] != "final_approval":
            if p["kind"] == "optimization_approval":
                run.resume({"approved": False})
            else:
                pytest.fail(f"Unexpected interrupt: {p}")

        snap3 = automl_service.get_experiment_snapshot(thread_id)
        st3 = {s["id"]: s for s in snap3["workflow"]["stages"]}
        assert st3["dataset_profiling"]["status"] == "completed"
        assert st3["assessment_approval"]["status"] == "completed"
        assert st3["planning"]["status"] == "completed"
        assert st3["model_execution"]["status"] == "completed"
        assert st3["critic_optimization"]["status"] == "completed"
        assert st3["final_evaluation"]["status"] == "waiting_approval"
        # Reporting MUST NOT have started before final approval!
        assert st3["reports_artifacts"]["status"] == "pending"
        assert snap3["workflow"]["report_state"] == "none"
        assert snap3["workflow"]["critic_verdict"] == "accept"
        assert snap3["stage"] == "AwaitingApproval"

        # Approve final export & reporting
        run.resume({"approved": True})
        snap4 = automl_service.get_experiment_snapshot(thread_id)
        assert snap4["stage"] == "Completed"
        assert snap4["workflow"]["report_state"] == "pdf_generated"
        st4 = {s["id"]: s for s in snap4["workflow"]["stages"]}
        assert all(st4[sid]["status"] == "completed" for sid in st4)
        assert all(st4[sid]["duration_ms"] is not None for sid in st4)

        kinds = {a["kind"] for a in snap4["artifacts"]}
        assert {"report_md", "report_pdf", "model", "results", "manifest"} <= kinds

        # Verify downloadable artifacts
        pdf_bytes, media, _ = automl_service.get_experiment_artifact(thread_id, "report_pdf")
        assert media == "application/pdf"
        assert pdf_bytes.startswith(b"%PDF")
        md_bytes, md_media, _ = automl_service.get_experiment_artifact(thread_id, "report_md")
        assert md_media == "text/markdown"
        assert b"PipeMind experiment report" in md_bytes

        # Live progress persisted on disk survives refresh
        live = read_live_progress(out_dir, thread_id)
        assert live.get("status") == "completed"
    finally:
        conn.close()


def test_reporting_failure_does_not_corrupt_completed_experiment(tmp_path, monkeypatch):
    out_dir = tmp_path / "outputs"
    out_dir.mkdir(parents=True, exist_ok=True)
    patched_settings = settings_mod.settings.__class__(
        **{
            **settings_mod.settings.__dict__,
            "output_dir": out_dir,
            "reports_dir": out_dir / "reports",
            "tracking_dir": tmp_path / "tracking",
        }
    )
    monkeypatch.setattr(automl_service, "settings", patched_settings)

    class _ExplodingReporting:
        def run(self, **_kwargs):
            raise RuntimeError("Simulated reporting crash")

    deps = _make_fake_deps(tmp_path)
    deps.reporting = _ExplodingReporting()
    conn = sqlite3.connect(out_dir / "checkpoints.sqlite", check_same_thread=False)
    saver = SqliteSaver(conn)
    thread_id = "thr-repfail-001"
    try:
        graph = build_main_graph(deps, saver)
        run = PipeMindRun(graph, thread_id)
        run.start(
            run_id="run-rf1",
            session_id=thread_id,
            experiment_id="exp-repfail-001",
            csv_path=str(Path("examples/Iris.csv").resolve()),
            objective="Classify Iris species",
        )
        run.resume(["Species"])
        run.resume({"approved": True})
        while (p := run.pending()) is not None:
            run.resume({"approved": p["kind"] == "final_approval"})

        state = run.state()
        assert state["status"] == "completed"
        assert state["reporting"]["report"]["status"] == "failed"
        assert "Simulated reporting crash" in state["reporting"]["report"]["error"]
        assert (out_dir / "exp-repfail-001" / "artifacts" / "final_model" / "model.pkl").is_file()

        snap = automl_service.get_experiment_snapshot(thread_id)
        assert snap["stage"] == "Completed"
        assert snap["workflow"]["report_state"] == "failed"
        assert {a["kind"] for a in snap["artifacts"]} >= {"model", "results", "manifest"}
    finally:
        conn.close()


def test_declined_final_approval_marks_cancelled_and_skips_reporting(tmp_path, monkeypatch):
    out_dir = tmp_path / "outputs"
    out_dir.mkdir(parents=True, exist_ok=True)
    patched_settings = settings_mod.settings.__class__(
        **{
            **settings_mod.settings.__dict__,
            "output_dir": out_dir,
            "reports_dir": out_dir / "reports",
            "tracking_dir": tmp_path / "tracking",
        }
    )
    monkeypatch.setattr(automl_service, "settings", patched_settings)

    deps = _make_fake_deps(tmp_path)
    conn = sqlite3.connect(out_dir / "checkpoints.sqlite", check_same_thread=False)
    saver = SqliteSaver(conn)
    thread_id = "thr-cancel-001"
    try:
        graph = build_main_graph(deps, saver)
        run = PipeMindRun(graph, thread_id)
        run.start(
            run_id="run-can1",
            session_id=thread_id,
            experiment_id="exp-cancel-001",
            csv_path=str(Path("examples/Iris.csv").resolve()),
            objective="Classify Iris species",
        )
        run.resume(["Species"])
        run.resume({"approved": True})
        while (p := run.pending()) is not None:
            run.resume({"approved": False})

        snap = automl_service.get_experiment_snapshot(thread_id)
        assert snap["stage"] == "Cancelled"
        assert snap["workflow"]["report_state"] == "none"
        st = {s["id"]: s for s in snap["workflow"]["stages"]}
        assert st["final_evaluation"]["status"] == "cancelled"
        assert st["reports_artifacts"]["status"] == "pending"
    finally:
        conn.close()


def test_failed_stage_preserves_completed_and_failure_details():
    state = {
        "status": "failed",
        "failed_node": "critic",
        "trace": ["load_dataset", "data_cleaning", "data_profiling", "assessment", "human_approval:approved",
                  "target_profiling", "planning_phase1", "planning_phase2", "plan_builder", "plan_validation",
                  "baseline_execution", "rule_validation", "critic:failed"],
        "task": {"task_context": {"task_type": "classification", "target_column": "Species", "objective": "Classify"}},
        "planning": {"plan_versions": [1], "plan": {"plan_version": 1, "models": [{"model_id": "m1"}]}},
        "execution": {"result_ref": "execution_result.json", "succeeded": ["m1"], "failed": []},
        "workflow_error": {"error_code": "RATE_LIMIT", "source_node": "critic", "message": "429 Too Many Requests"},
        "errors": ["[critic] 429 Too Many Requests"],
    }
    wf = build_workflow_view(state=state, pending=None, live_progress=None, artifacts=[])
    by_id = {s["id"]: s for s in wf["stages"]}
    assert by_id["dataset_profiling"]["status"] == "completed"
    assert by_id["assessment_approval"]["status"] == "completed"
    assert by_id["planning"]["status"] == "completed"
    assert by_id["model_execution"]["status"] == "completed"
    assert by_id["critic_optimization"]["status"] == "failed"
    assert "429 Too Many Requests" in by_id["critic_optimization"]["error"]
    assert by_id["final_evaluation"]["status"] == "pending"
    assert by_id["reports_artifacts"]["status"] == "pending"
