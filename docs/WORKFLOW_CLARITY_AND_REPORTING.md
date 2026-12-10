# PipeMind — AutoML Workflow Clarity & PDF Reporting Integration

## 1. Canonical 7-Stage AutoML Workflow

PipeMind maps every LangGraph execution node and human-in-the-loop gate to seven ordered workflow stages in `core/graph/progress.py`:

| Stage | Name | Agent / Service | Graph Nodes |
|---|---|---|---|
| 1 | Dataset Profiling | Data Profiler | `load_dataset`, `data_cleaning`, `data_profiling` |
| 2 | Assessment & Target Approval | Assessment Agent | `assessment`, `human_clarification`, `human_approval` |
| 3 | Planning | Planning Agent | `target_profiling`, `planning_phase1`, `planning_clarification`, `planning_phase2`, `plan_builder`, `plan_validation` |
| 4 | Model Execution | Execution Agent | `baseline_execution` (+ `exec_subgraph`: `prepare`, `execute_model`, `collect`) |
| 5 | Critic & Optimization | Critic & Optimization | `rule_validation`, `critic`, `revision_planning`, `revision_execution`, `select_best_version`, `optimization_assessment`, `user_optimization_approval`, `optimization_planning`, `candidate_generation`, `optimization_execution`, `candidate_comparison` |
| 6 | Final Evaluation | Final Evaluator | `final_result`, `final_user_approval` |
| 7 | Reports & Artifacts | Reporting Agent | `reporting`, `registry` |

### Stage States
Each stage reports one of: `completed`, `running`, `pending`, `waiting_approval`, `failed`, or `cancelled`.
- Stages are never marked `completed` before their underlying graph operations succeed.
- Workflow status (`Completed`, `Failed`, `Cancelled`, `AwaitingApproval`, etc.) remains strictly separate from the Critic verdict (`accept` / `revise`).
- `Reports & Artifacts` never starts before `final_result` and `final_user_approval` complete.

## 2. Live Execution Tracking & API Integration

- **Python (`core/graph/progress.py`, `core/graph/nodes.py`, `core/graph/exec_subgraph.py`, `services/automl_service.py`):**
  - `guarded` records node entry, completion, failure, and elapsed duration into `outputs/live_progress/<thread_id>.json`.
  - Interrupt nodes record `waiting_human` and the active interrupt payload.
  - The execution subgraph updates per-model progress counts (`completed_models`, `failed_models`, `total_models`, `current_model`).
  - `get_experiment_snapshot` merges `checkpoints.sqlite`, `live_progress`, and on-disk artifacts into `workflow` and `artifacts`.
- **ASP.NET Core (`ExperimentController.cs`, `ExperimentService.cs`, `ExperimentBackgroundService.cs`, `Dtos.cs`):**
  - `GET /api/v1/experiments/{id}` and `GET /api/v1/experiments/{id}/status` return `workflow` and `artifacts` (live from Python while active, persisted in `LogsJson` once terminal).
  - `GET /api/v1/experiments/{id}/artifacts/{artifactKind}` streams `report_md`, `report_pdf`, `bundle`, `model`, `manifest`, and `results`.

## 3. Professional PDF Reporting (`agents/reporting/`)

Required layout:

```text
agents/
└── reporting/
    ├── md_to_pdf.py
    └── skills/
        └── pdf/
            └── SKILL.md
```

- `ReportGenerator` builds the factual `report.md` from tracking/state data only (read-only).
- `PDFReportService` runs `generate_pdf_with_plan` using `agents/reporting/skills/pdf/SKILL.md` (`CONTRACT` JSON design plan), falling back deterministically to `agents/reporting/md_to_pdf.py` (PipeMind brown-and-beige palette: `#482B19`, `#684126`, `#8B6245`, `#F1E8E0`, `#FAF7F4`, `#34271F`).
- If PDF rendering fails, `ReportingAgent` preserves `report.md` and records `pdf_status="failed"` + `pdf_error`. The `reporting` graph node isolates reporting exceptions so completed model evaluations and exported artifacts (`model.pkl`, `manifest.json`, `results.json`) are never corrupted.

## 4. Verification & Deployment Notes

### Environment Variables (Reporting)
- `PDF_AGENT_MODE`: `auto` (default, LLM design planner + deterministic fallback), `agent`, or `template` (deterministic `md_to_pdf.py` only).
- `REPORTING_LLM_PROVIDER` / `REPORTING_LLM_MODEL`: optional; if unset or unavailable, `PDFReportService` uses `md_to_pdf.py` automatically.

### Running Tests
- **Python offline suite:**
  ```powershell
  .venv\Scripts\python.exe -m pytest tests\test_workflow_clarity_and_reporting.py tests\test_workflow_offline.py tests\test_artifacts.py tests\test_api_server.py -v
  ```
- **ASP.NET Core unit & contract tests:**
  ```powershell
  dotnet test backend\src\TheAnalyst.API.Tests\TheAnalyst.API.Tests.csproj
  ```
- **Flutter widget & contract tests (requires Git-cloned Flutter SDK):**
  ```powershell
  cd apps\web\Frontend
  flutter analyze
  flutter test
  ```
