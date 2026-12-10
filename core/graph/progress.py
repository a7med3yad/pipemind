"""Real-time workflow progress tracking and canonical 7-stage projection.

This module observes real LangGraph node execution and checkpointed state without
altering orchestration logic or fabricating progress percentages.
"""
from __future__ import annotations

from datetime import datetime, timezone
import json
import os
from pathlib import Path
import tempfile
import threading
from typing import Any

from services.validation.input_validator import ensure_within_directory, sanitize_identifier

STAGE_DEFINITIONS: tuple[dict[str, Any], ...] = (
    {
        "id": "dataset_profiling",
        "order": 1,
        "name": "Dataset Profiling",
        "agent": "Data Profiler",
        "default_description": "Validate dataset schema, clean duplicates, and compute column statistics.",
        "nodes": ("load_dataset", "data_cleaning", "data_profiling"),
    },
    {
        "id": "assessment_approval",
        "order": 2,
        "name": "Assessment & Target Approval",
        "agent": "Assessment Agent",
        "default_description": "Identify ML task type, target variable, and obtain user confirmation.",
        "nodes": ("assessment", "human_clarification", "human_approval"),
    },
    {
        "id": "planning",
        "order": 3,
        "name": "Planning",
        "agent": "Planning Agent",
        "default_description": "Profile target variable, select candidate models, preprocessing, and split strategy.",
        "nodes": ("target_profiling", "planning_phase1", "planning_clarification", "planning_phase2", "plan_builder", "plan_validation"),
    },
    {
        "id": "model_execution",
        "order": 4,
        "name": "Model Execution",
        "agent": "Execution Agent",
        "default_description": "Train and validate candidate models inside the isolated sandbox.",
        "nodes": ("baseline_execution",),
    },
    {
        "id": "critic_optimization",
        "order": 5,
        "name": "Critic & Optimization",
        "agent": "Critic & Optimization",
        "default_description": "Audit execution validity, review revisions, and run approved hyperparameter optimization.",
        "nodes": (
            "rule_validation",
            "critic",
            "revision_planning",
            "revision_execution",
            "select_best_version",
            "optimization_assessment",
            "user_optimization_approval",
            "optimization_planning",
            "candidate_generation",
            "optimization_execution",
            "candidate_comparison",
        ),
    },
    {
        "id": "final_evaluation",
        "order": 6,
        "name": "Final Evaluation",
        "agent": "Final Evaluator",
        "default_description": "Evaluate the selected winning model once on the held-out test set.",
        "nodes": ("final_result", "final_user_approval"),
    },
    {
        "id": "reports_artifacts",
        "order": 7,
        "name": "Reports & Artifacts",
        "agent": "Reporting Agent",
        "default_description": "Export the final model bundle, generate Markdown & PDF reports, and register artifacts.",
        "nodes": ("reporting", "registry"),
    },
)

STAGE_BY_ID = {s["id"]: s for s in STAGE_DEFINITIONS}
NODE_TO_STAGE: dict[str, str] = {
    node: stage["id"]
    for stage in STAGE_DEFINITIONS
    for node in stage["nodes"]
}

NODE_ACTIVITY_MESSAGES: dict[str, str] = {
    "load_dataset": "Loading and validating the uploaded dataset.",
    "data_cleaning": "Cleaning empty and duplicate rows from the dataset.",
    "data_profiling": "Profiling the uploaded dataset.",
    "assessment": "Identifying the target variable and ML task type.",
    "human_clarification": "Waiting for user clarification on task assessment.",
    "human_approval": "Waiting for user approval of target variable and objective.",
    "target_profiling": "Profiling the approved target column.",
    "planning_phase1": "Preparing the experiment plan and selecting candidate models.",
    "planning_clarification": "Waiting for user clarification on experiment planning.",
    "planning_phase2": "Configuring evaluation metrics and data split strategy.",
    "plan_builder": "Building the immutable execution plan.",
    "plan_validation": "Validating the execution plan against dataset schema.",
    "baseline_execution": "Training candidate models.",
    "rule_validation": "Validating model execution results and leakage rules.",
    "critic": "Reviewing experiment results.",
    "revision_planning": "Planning Critic-recommended revisions.",
    "revision_execution": "Retraining models for the revised plan.",
    "select_best_version": "Selecting the best reviewed plan version.",
    "optimization_assessment": "Assessing whether hyperparameter optimization is warranted.",
    "user_optimization_approval": "Waiting for user approval to run hyperparameter optimization.",
    "optimization_planning": "Preparing approved optimization search space.",
    "candidate_generation": "Generating bounded optimization candidates.",
    "optimization_execution": "Running approved optimization.",
    "candidate_comparison": "Comparing optimization candidates against baseline.",
    "final_result": "Evaluating the final model.",
    "final_user_approval": "Waiting for user approval to export model and generate reports.",
    "reporting": "Generating the experiment report.",
    "registry": "Registering final model and report artifacts.",
    "failure": "Classifying workflow failure.",
    "retry_router": "Preparing to retry from the failed stage.",
}

_PROGRESS_LOCK = threading.Lock()


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def _parse_iso(ts: str | None) -> datetime | None:
    if not ts:
        return None
    try:
        return datetime.fromisoformat(ts.replace("Z", "+00:00"))
    except ValueError:
        return None


def _duration_ms(started_at: str | None, completed_at: str | None) -> int | None:
    s = _parse_iso(started_at)
    e = _parse_iso(completed_at)
    if s is None or e is None:
        return None
    return max(0, int((e - s).total_seconds() * 1000))


def _progress_file(output_dir: str | Path, thread_id: str) -> Path | None:
    if not output_dir or not thread_id:
        return None
    try:
        safe = sanitize_identifier(str(thread_id), "thread_id")
        root = Path(output_dir).resolve() / "live_progress"
        root.mkdir(parents=True, exist_ok=True)
        return ensure_within_directory(root / f"{safe}.json", root)
    except Exception:
        return None


def read_live_progress(output_dir: str | Path, thread_id: str) -> dict[str, Any]:
    path = _progress_file(output_dir, thread_id)
    if path is None or not path.is_file():
        return {}
    try:
        with _PROGRESS_LOCK:
            return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {}


def _mutate_progress(output_dir: str | Path, thread_id: str, updater) -> None:
    path = _progress_file(output_dir, thread_id)
    if path is None:
        return
    with _PROGRESS_LOCK:
        data: dict[str, Any] = {}
        if path.is_file():
            try:
                data = json.loads(path.read_text(encoding="utf-8"))
            except Exception:
                data = {}
        updater(data)
        data["updated_at"] = _utc_now()
        fd, tmp = tempfile.mkstemp(dir=path.parent, suffix=".tmp")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fh:
                json.dump(data, fh, ensure_ascii=False, indent=2, default=str)
            os.replace(tmp, path)
        finally:
            if os.path.exists(tmp):
                os.unlink(tmp)


def _normalize_trace_node(entry: str) -> str:
    raw = str(entry or "")
    if ":" in raw:
        head, _tail = raw.split(":", 1)
        if head in NODE_TO_STAGE:
            return head
    return raw


def _stage_for_interrupt(pending: dict[str, Any] | None) -> str | None:
    if not isinstance(pending, dict):
        return None
    kind = str(pending.get("kind") or "")
    if kind == "assessment_approval":
        return "assessment_approval"
    if kind == "clarification":
        return "planning" if pending.get("stage") == "planning" else "assessment_approval"
    if kind == "optimization_approval":
        return "critic_optimization"
    if kind == "final_approval":
        return "final_evaluation"
    return None


def _interrupt_message(pending: dict[str, Any] | None) -> str | None:
    if not isinstance(pending, dict):
        return None
    kind = str(pending.get("kind") or "")
    if kind == "clarification":
        stage = pending.get("stage")
        return (
            "Waiting for your clarification answers to finalize the experiment plan."
            if stage == "planning"
            else "Waiting for your clarification answers to identify the task and target variable."
        )
    if kind == "assessment_approval":
        target = pending.get("target_column")
        task = pending.get("task_type")
        if target:
            return f"Waiting for target approval ({task or 'ML'} targeting '{target}')."
        return "Waiting for objective, task type, and target approval."
    if kind == "optimization_approval":
        return "Waiting for user approval to run bounded hyperparameter optimization."
    if kind == "final_approval":
        return "Final evaluation complete; waiting for approval to export model and generate reports."
    return "Waiting for user input."


def record_node_started(
    *,
    output_dir: str | Path,
    thread_id: str | None,
    node: str,
    state: dict[str, Any],
) -> None:
    if not thread_id:
        return
    stage_id = NODE_TO_STAGE.get(node)
    now = _utc_now()

    def _update(data: dict[str, Any]) -> None:
        data["thread_id"] = thread_id
        data["experiment_id"] = state.get("experiment_id") or data.get("experiment_id")
        data["run_id"] = state.get("run_id") or data.get("run_id")
        data["status"] = "running"
        data["active_node"] = node
        data["active_stage"] = stage_id
        data["waiting_for_input"] = False
        data["pending_interrupt"] = None
        data["activity_message"] = NODE_ACTIVITY_MESSAGES.get(node, f"Running {node.replace('_', ' ')}.")
        data["current_agent"] = STAGE_BY_ID[stage_id]["agent"] if stage_id in STAGE_BY_ID else "PipeMind Orchestrator"

        events = list(data.get("node_events") or [])
        events.append({
            "node": node,
            "stage": stage_id,
            "status": "running",
            "started_at": now,
            "completed_at": None,
            "duration_s": None,
        })
        data["node_events"] = events[-80:]

        if stage_id:
            timings = dict(data.get("stage_timings") or {})
            st = dict(timings.get(stage_id) or {})
            st.setdefault("started_at", now)
            st["last_started_at"] = now
            st["completed_at"] = None
            st["status"] = "running"
            timings[stage_id] = st
            data["stage_timings"] = timings

        # Reset transient model progress when entering a new model execution phase.
        if node in ("baseline_execution", "revision_execution", "optimization_execution"):
            plan = (state.get("planning") or {}).get("plan") or {}
            total = len(plan.get("models") or []) if node != "optimization_execution" else len((state.get("optimization") or {}).get("candidates") or [])
            data["experiment_progress"] = {
                "mode": "baseline" if node == "baseline_execution" else ("revision" if node == "revision_execution" else "optimization"),
                "plan_version": plan.get("plan_version"),
                "total_models": total,
                "completed_models": 0,
                "failed_models": 0,
                "current_model": None,
                "revision_count": (state.get("revision") or {}).get("count", 0),
                "max_revisions": (state.get("revision") or {}).get("max"),
            }

    _mutate_progress(output_dir, thread_id, _update)


def record_node_finished(
    *,
    output_dir: str | Path,
    thread_id: str | None,
    node: str,
    status: str,
    duration_s: float,
    out: dict[str, Any] | None = None,
) -> None:
    if not thread_id:
        return
    stage_id = NODE_TO_STAGE.get(node)
    now = _utc_now()
    out = out or {}

    def _update(data: dict[str, Any]) -> None:
        events = list(data.get("node_events") or [])
        for ev in reversed(events):
            if ev.get("node") == node and ev.get("status") == "running":
                ev["status"] = "failed" if status == "error" else "completed"
                ev["completed_at"] = now
                ev["duration_s"] = round(max(0.0, float(duration_s)), 4)
                break
        data["node_events"] = events

        if stage_id:
            timings = dict(data.get("stage_timings") or {})
            st = dict(timings.get(stage_id) or {})
            st.setdefault("started_at", now)
            st["completed_at"] = now
            st["status"] = "failed" if status == "error" else "completed"
            prev_ms = int(st.get("accumulated_ms") or 0)
            st["accumulated_ms"] = prev_ms + max(0, int(round(duration_s * 1000)))
            timings[stage_id] = st
            data["stage_timings"] = timings

        if status == "error" or out.get("status") == "failed":
            data["status"] = "failed"
            data["active_node"] = node
            data["active_stage"] = stage_id
            werr = out.get("workflow_error") or {}
            msg = werr.get("message") or (out.get("errors") or [None])[-1] or f"Stage '{node}' failed."
            data["activity_message"] = str(msg)
        elif out.get("status") == "completed":
            data["status"] = "completed"
            data["active_node"] = node
            data["active_stage"] = stage_id
            data["activity_message"] = "Workflow completed successfully."

    _mutate_progress(output_dir, thread_id, _update)


def record_waiting_human(
    *,
    output_dir: str | Path,
    thread_id: str | None,
    node: str,
    interrupt_payload: dict[str, Any],
) -> None:
    if not thread_id:
        return
    stage_id = _stage_for_interrupt(interrupt_payload) or NODE_TO_STAGE.get(node)
    now = _utc_now()

    def _update(data: dict[str, Any]) -> None:
        data["status"] = "waiting_human"
        data["active_node"] = node
        data["active_stage"] = stage_id
        data["waiting_for_input"] = True
        data["pending_interrupt"] = interrupt_payload
        data["activity_message"] = _interrupt_message(interrupt_payload)
        data["current_agent"] = STAGE_BY_ID[stage_id]["agent"] if stage_id in STAGE_BY_ID else "PipeMind Orchestrator"
        if stage_id:
            timings = dict(data.get("stage_timings") or {})
            st = dict(timings.get(stage_id) or {})
            st.setdefault("started_at", now)
            st["status"] = "waiting_approval"
            timings[stage_id] = st
            data["stage_timings"] = timings

    _mutate_progress(output_dir, thread_id, _update)


def record_human_resumed(
    *,
    output_dir: str | Path,
    thread_id: str | None,
    node: str,
    outcome_status: str = "running",
) -> None:
    if not thread_id:
        return
    stage_id = NODE_TO_STAGE.get(node)
    now = _utc_now()

    def _update(data: dict[str, Any]) -> None:
        data["waiting_for_input"] = False
        data["pending_interrupt"] = None
        data["status"] = outcome_status
        if stage_id:
            timings = dict(data.get("stage_timings") or {})
            st = dict(timings.get(stage_id) or {})
            st["completed_at"] = now
            st["status"] = "rejected" if outcome_status == "rejected" else "completed"
            timings[stage_id] = st
            data["stage_timings"] = timings

    _mutate_progress(output_dir, thread_id, _update)


def record_model_progress(
    *,
    output_dir: str | Path,
    thread_id: str | None,
    mode: str,
    total_models: int,
    completed_models: int,
    failed_models: int,
    current_model: str | None,
    plan_version: int | None = None,
) -> None:
    if not thread_id:
        return

    def _update(data: dict[str, Any]) -> None:
        prog = dict(data.get("experiment_progress") or {})
        prog.update({
            "mode": mode,
            "plan_version": plan_version or prog.get("plan_version"),
            "total_models": total_models,
            "completed_models": completed_models,
            "failed_models": failed_models,
            "current_model": current_model,
        })
        data["experiment_progress"] = prog
        if current_model:
            step = min(total_models, completed_models + failed_models + 1) if total_models else (completed_models + 1)
            prefix = (
                "Running approved optimization"
                if mode == "optimization"
                else ("Retraining revised models" if mode == "revision" else "Training candidate models")
            )
            data["activity_message"] = (
                f"{prefix} ({step}/{total_models}: {current_model})."
                if total_models
                else f"{prefix} ({current_model})."
            )

    _mutate_progress(output_dir, thread_id, _update)


def _compute_report_state(raw_status: str, active_stage: str | None, report: dict[str, Any] | None, artifacts: list[dict[str, Any]]) -> str:
    if active_stage == "reports_artifacts" and raw_status == "running":
        return "in_progress"
    rep = report if isinstance(report, dict) else {}
    has_md = any(a.get("kind") == "report_md" for a in artifacts)
    has_pdf = any(a.get("kind") == "report_pdf" for a in artifacts)
    if has_pdf:
        return "pdf_generated"
    pdf_status = str(rep.get("pdf_status") or "").lower()
    rep_status = str(rep.get("status") or "").lower()
    if has_md and (pdf_status == "failed" or rep.get("pdf_error") or rep_status == "partial"):
        return "pdf_failed"
    if has_md:
        return "markdown_only"
    if rep_status == "failed" or rep.get("error"):
        return "failed"
    return "none"


def build_existing_artifacts(
    *,
    exp_dir: Path | None,
    report: dict[str, Any] | None,
    manifest: dict[str, Any] | None,
    final_result: dict[str, Any] | None,
    reports_root: Path | None,
    output_root: Path | None,
) -> list[dict[str, Any]]:
    """Build metadata for artifacts that genuinely exist on disk."""
    artifacts: list[dict[str, Any]] = []
    rep = report if isinstance(report, dict) else {}

    def _file_info(path_str: str | None, allowed_roots: list[Path]) -> tuple[Path, int, str] | None:
        if not path_str:
            return None
        try:
            cand = Path(str(path_str)).resolve()
            ok = False
            for root in allowed_roots:
                try:
                    ensure_within_directory(cand, root.resolve())
                    ok = True
                    break
                except ValueError:
                    continue
            if not ok or not cand.is_file():
                return None
            stat = cand.stat()
            ts = datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(timespec="seconds")
            return cand, stat.st_size, ts
        except Exception:
            return None

    roots = [r for r in (reports_root, output_root, exp_dir) if r is not None]

    md_info = _file_info(rep.get("markdown_path"), roots)
    if md_info is not None:
        _, size_b, ts = md_info
        artifacts.append({
            "kind": "report_md",
            "name": "Experiment Markdown Report",
            "file_type": "Markdown (.md)",
            "status": "available",
            "created_at": rep.get("created_at") or ts,
            "size_bytes": size_b,
            "download_kind": "report_md",
        })

    pdf_info = _file_info(rep.get("pdf_path"), roots)
    if pdf_info is not None:
        _, size_b, ts = pdf_info
        artifacts.append({
            "kind": "report_pdf",
            "name": "Professional PDF Report",
            "file_type": "PDF (.pdf)",
            "status": str(rep.get("pdf_status") or "generated"),
            "method": rep.get("pdf_method"),
            "created_at": rep.get("created_at") or ts,
            "size_bytes": size_b,
            "download_kind": "report_pdf",
        })

    if exp_dir is not None:
        final_dir = exp_dir / "artifacts" / "final_model"
        model_path = final_dir / "model.pkl"
        if model_path.is_file():
            stat = model_path.stat()
            artifacts.append({
                "kind": "model",
                "name": "Trained Model Artifact",
                "file_type": "Pickle Pipeline (.pkl / .zip bundle)",
                "status": "available",
                "created_at": datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(timespec="seconds"),
                "size_bytes": stat.st_size,
                "sha256": (manifest or {}).get("model_sha256"),
                "download_kind": "bundle",
            })

        results_path = final_dir / "results.json"
        if not results_path.is_file():
            results_path = exp_dir / "final_result.json"
        if results_path.is_file():
            stat = results_path.stat()
            artifacts.append({
                "kind": "results",
                "name": "Evaluation Results",
                "file_type": "JSON (.json)",
                "status": "available",
                "created_at": datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(timespec="seconds"),
                "size_bytes": stat.st_size,
                "download_kind": "results" if (final_dir / "results.json").is_file() else None,
            })

        manifest_path = final_dir / "manifest.json"
        if manifest_path.is_file():
            stat = manifest_path.stat()
            artifacts.append({
                "kind": "manifest",
                "name": "Reproducibility Information",
                "file_type": "Manifest JSON (.json)",
                "status": "available",
                "created_at": datetime.fromtimestamp(stat.st_mtime, tz=timezone.utc).isoformat(timespec="seconds"),
                "size_bytes": stat.st_size,
                "sha256": (manifest or {}).get("model_sha256"),
                "download_kind": "manifest",
            })

    return artifacts


def build_workflow_view(
    *,
    state: dict[str, Any],
    pending: dict[str, Any] | None,
    live_progress: dict[str, Any] | None,
    artifacts: list[dict[str, Any]],
) -> dict[str, Any]:
    """Project authoritative LangGraph state + live node progress onto the 7 workflow stages."""
    live = live_progress if isinstance(live_progress, dict) else {}
    trace = [str(t) for t in (state.get("trace") or [])]
    norm_trace = [_normalize_trace_node(t) for t in trace]
    raw_status = str(state.get("status") or live.get("status") or "running").lower()
    failed_node = state.get("failed_node")
    workflow_error = state.get("workflow_error") if isinstance(state.get("workflow_error"), dict) else None
    errors = [str(e) for e in (state.get("errors") or [])]
    report = (state.get("reporting") or {}).get("report")
    final_result = state.get("final_result") if isinstance(state.get("final_result"), dict) else None
    critic = (state.get("validation") or {}).get("critic") if isinstance(state.get("validation"), dict) else None
    optimization = state.get("optimization") if isinstance(state.get("optimization"), dict) else {}

    pending_stage = _stage_for_interrupt(pending)
    live_active_node = live.get("active_node")
    live_active_stage = live.get("active_stage") or (NODE_TO_STAGE.get(str(live_active_node)) if live_active_node else None)
    last_trace_node = norm_trace[-1] if norm_trace else None
    last_trace_stage = NODE_TO_STAGE.get(last_trace_node) if last_trace_node else None

    failed_stage = NODE_TO_STAGE.get(str(failed_node)) if failed_node else None
    if raw_status == "failed" and not failed_stage and workflow_error:
        failed_stage = NODE_TO_STAGE.get(str(workflow_error.get("source_node") or ""))
    if raw_status == "failed" and not failed_stage:
        failed_stage = live_active_stage or last_trace_stage

    # Determine completion from actual checkpointed state transitions (never fabricated).
    stage_completed = {
        "dataset_profiling": "data_profiling" in norm_trace or bool((state.get("task") or {}).get("assessment")),
        "assessment_approval": "human_approval:approved" in trace or bool((state.get("task") or {}).get("task_context")),
        "planning": bool((state.get("planning") or {}).get("plan_versions")) and (
            "baseline_execution" in norm_trace
            or live_active_stage in ("model_execution", "critic_optimization", "final_evaluation", "reports_artifacts")
        ),
        "model_execution": "baseline_execution" in norm_trace and bool((state.get("execution") or {}).get("result_ref")),
        "critic_optimization": final_result is not None or "final_result" in norm_trace,
        "final_evaluation": "final_user_approval:approved" in trace or "reporting" in norm_trace or raw_status == "completed",
        "reports_artifacts": raw_status == "completed" or "registry" in norm_trace,
    }

    # If awaiting approval/clarification inside assessment or planning, it is NOT completed yet.
    if pending_stage == "assessment_approval":
        stage_completed["assessment_approval"] = False
    if pending_stage == "planning":
        stage_completed["planning"] = False
    if pending_stage == "critic_optimization":
        stage_completed["critic_optimization"] = False
    if pending_stage == "final_evaluation":
        stage_completed["final_evaluation"] = False

    stage_timings = live.get("stage_timings") if isinstance(live.get("stage_timings"), dict) else {}
    node_events = live.get("node_events") if isinstance(live.get("node_events"), list) else []

    active_stage: str | None = None
    if pending_stage:
        active_stage = pending_stage
    elif raw_status == "failed":
        active_stage = failed_stage
    elif raw_status == "rejected":
        active_stage = "final_evaluation" if "final_user_approval:declined" in trace else (live_active_stage or last_trace_stage)
    elif raw_status == "completed":
        active_stage = "reports_artifacts"
    else:
        active_stage = live_active_stage or last_trace_stage or "dataset_profiling"

    stages_out: list[dict[str, Any]] = []
    for meta in STAGE_DEFINITIONS:
        sid = meta["id"]
        timing = stage_timings.get(sid) if isinstance(stage_timings.get(sid), dict) else {}
        started_at = timing.get("started_at")
        completed_at = timing.get("completed_at")
        duration_ms = timing.get("accumulated_ms")
        if duration_ms is None and started_at and completed_at:
            duration_ms = _duration_ms(started_at, completed_at)

        if raw_status == "failed" and sid == failed_stage:
            st_status = "failed"
        elif raw_status == "rejected" and sid == active_stage:
            st_status = "cancelled"
        elif pending_stage == sid:
            st_status = "waiting_approval"
        elif stage_completed.get(sid):
            st_status = "completed"
        elif raw_status in ("running", "waiting_human") and sid == active_stage:
            st_status = "running"
        elif raw_status == "rejected" and not stage_completed.get(sid):
            st_status = "pending"
        else:
            st_status = "pending"

        # Stage-specific truthful description
        desc = meta["default_description"]
        stage_err: str | None = None
        if st_status == "waiting_approval" and pending_stage == sid:
            desc = _interrupt_message(pending) or desc
        elif st_status == "failed":
            err_msg = (workflow_error or {}).get("message") or (errors[-1] if errors else None) or "Stage failed."
            stage_err = str(err_msg)
            desc = stage_err[:180]
        elif st_status == "running" and sid == live_active_stage and live.get("activity_message"):
            desc = str(live["activity_message"])
        elif sid == "reports_artifacts" and isinstance(report, dict):
            if report.get("pdf_status") == "failed" and report.get("markdown_exists"):
                desc = "Markdown report generated; PDF generation failed (preserved details below)."
            elif report.get("status") == "failed":
                desc = f"Report generation failed: {report.get('error') or 'see technical details.'}"
            elif report.get("pdf_exists"):
                desc = "Final model bundle, Markdown report, and PDF report ready."

        stage_nodes = [
            ev for ev in node_events
            if isinstance(ev, dict) and (ev.get("stage") == sid or ev.get("node") in meta["nodes"])
        ]

        stages_out.append({
            "id": sid,
            "order": meta["order"],
            "name": meta["name"],
            "agent": meta["agent"],
            "status": st_status,
            "description": desc,
            "started_at": started_at,
            "completed_at": completed_at,
            "duration_ms": duration_ms if st_status in ("completed", "failed", "cancelled") else None,
            "error": stage_err,
            "nodes": stage_nodes,
        })

    # Overall activity summary
    if pending is not None:
        activity_message = _interrupt_message(pending) or "Waiting for user input."
    elif raw_status == "failed":
        err_msg = (workflow_error or {}).get("message") or (errors[-1] if errors else None) or "Workflow failed."
        activity_message = f"Workflow failed at {failed_node or active_stage or 'unknown step'}: {err_msg}"
    elif raw_status == "rejected":
        activity_message = "Experiment cancelled by user."
    elif raw_status == "completed":
        if isinstance(report, dict) and report.get("pdf_status") == "failed":
            activity_message = "Experiment completed and model exported. Markdown report is ready; PDF generation failed."
        else:
            activity_message = "AutoML workflow completed. Final model and reports are ready."
    elif live.get("activity_message"):
        activity_message = str(live["activity_message"])
    elif last_trace_node:
        activity_message = NODE_ACTIVITY_MESSAGES.get(last_trace_node, f"Running {last_trace_node.replace('_', ' ')}.")
    else:
        activity_message = "Initializing AutoML workflow."

    plan = (state.get("planning") or {}).get("plan") or {}
    execution = state.get("execution") or {}
    revision = state.get("revision") or {}
    exp_progress = dict(live.get("experiment_progress") or {})
    if not exp_progress and (plan or execution):
        exp_progress = {
            "mode": execution.get("mode") or ("baseline" if plan else None),
            "plan_version": execution.get("plan_version") or plan.get("plan_version"),
            "total_models": len(plan.get("models") or []),
            "completed_models": len(execution.get("succeeded") or []),
            "failed_models": len(execution.get("failed") or []),
            "current_model": None,
            "revision_count": revision.get("count", 0),
            "max_revisions": revision.get("max"),
        }
    if optimization:
        exp_progress["optimization_rounds_done"] = optimization.get("rounds_done", 0)
        exp_progress["optimization_budget"] = optimization.get("budget")

    current_stage_meta = STAGE_BY_ID.get(active_stage or "")
    report_state = _compute_report_state(raw_status, active_stage, report if isinstance(report, dict) else None, artifacts)

    return {
        "stages": stages_out,
        "current_stage_id": active_stage,
        "current_stage_name": current_stage_meta["name"] if current_stage_meta else None,
        "current_node": live_active_node or last_trace_node,
        "current_agent": (
            current_stage_meta["agent"] if current_stage_meta else live.get("current_agent") or "PipeMind Orchestrator"
        ),
        "activity_message": activity_message,
        "waiting_for_input": pending is not None,
        "user_action_required": _interrupt_message(pending) if pending is not None else None,
        "critic_verdict": (critic or {}).get("verdict") or (final_result or {}).get("critic_verdict"),
        "experiment_progress": exp_progress,
        "report_state": report_state,
        "artifacts": artifacts,
    }
