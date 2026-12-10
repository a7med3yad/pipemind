# PipeMind

PipeMind is a unified enterprise **AutoML & Data Intelligence Platform** combining:
1. **Flutter Web / Desktop Frontend** (`apps/web/Frontend/`): Authentication, dataset upload & profiling, KPI dashboards, AI Copilot, analytical reports, and interactive AutoML experiments + model comparison/export.
2. **ASP.NET Core 10 Backend** (`backend/src/TheAnalyst.API/`): Authoritative REST API (`/api/v1/...`), Identity/JWT + refresh tokens, PostgreSQL persistence, MinIO/AWS S3 storage, and background AutoML orchestration.
3. **Python AI & AutoML Engine** (`services/api_server.py`, `core/graph/`, `agents/`): Tabular profiling/forecasting/cleaning + LangGraph AutoML orchestrated with **E2B Code Interpreter** as the isolated execution sandbox.

---

## Architecture Overview

```
Flutter Web (:3000) ─> ASP.NET Core 10 API (:8080) ─> Python AI/AutoML Service (:8001) ─> E2B Sandbox
                           ├─ PostgreSQL 16
                           └─ MinIO / AWS S3
```

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), [docs/API_REFERENCE.md](docs/API_REFERENCE.md), [docs/FLUTTER_API_MAPPING.md](docs/FLUTTER_API_MAPPING.md), and [docs/PYTHON_INTEGRATION.md](docs/PYTHON_INTEGRATION.md).

---

## Python AutoML Workflow Overview

1. **Dataset Profiling & Cleaning**: Validates CSV inputs, removes all-null and exact-duplicate rows, hashes the raw file, and profiles columns.
2. **Objective & Target Assessment**: Identifies ML objective, task type (`classification` / `regression`), target column, and excluded columns; requests user clarification if ambiguous.
3. **Human Approval**: Confirms objective, task type, and target before profiling target values.
4. **Experiment Planning**: Phase 1 selects up to 3 models, features, and per-column preprocessing; Phase 2 selects shared evaluation metrics and data splitting.
5. **Isolated E2B Sandbox Execution**: Generates per-model `train.py` scripts, validates AST policy, and trains inside an internet-disabled E2B sandbox using development-only rows (`train` + `validation`).
6. **Rule Validation & Critic Review**: Runs deterministic split/artifact checks plus Critic review, with bounded automatic revision (`MAX_REVISIONS`) and selective retraining.
7. **Human-Gated Bounded Optimization**: Optionally runs randomized hyperparameter search within `OPTIMIZATION_MAX_TRAININGS` using the exact baseline split.
8. **Final Held-Out Evaluation & Export**: Evaluates the single validation-selected model once on held-out test rows locally, requests final approval, and exports the fitted pipeline + metadata + Markdown/PDF report.

---

## Prerequisites

- **Docker** (Docker Desktop or Docker Engine + Compose v2) for full-stack containerized deployment
- Or for standalone local development: **Python 3.11+**, **.NET 10 SDK**, **Flutter SDK 3.41+**, PostgreSQL 16, MinIO
- An **E2B** account and `E2B_API_KEY` (with custom template `E2B_TEMPLATE_ID` matching `sandbox/requirements.sandbox.txt`)
- An OpenAI-compatible LLM API key (e.g., `OPENROUTER_API_KEY` or `GROQ_API_KEY`)

---

## Quick Start with Docker (Full Stack)

1. **Copy environment template and configure secrets**

   **Windows PowerShell**
   ```powershell
   Copy-Item .env.example .env
   ```
   **macOS / Linux**
   ```bash
   cp .env.example .env
   ```
   Edit `.env` and set strong values for `JWT_SIGNING_KEY`, `AI_SERVICE_API_KEY`, `POSTGRES_PASSWORD`, `MINIO_ROOT_PASSWORD`, `OPENROUTER_API_KEY`, `E2B_API_KEY`, and `E2B_TEMPLATE_ID`.

2. **Build and start the platform**
   ```bash
   docker compose up --build -d
   ```
   - Web UI: `http://localhost:3000`
   - .NET API / Scalar Docs: `http://localhost:8080/scalar/v1`
   - Python AI Service Health: `http://localhost:8001/health/ready`

3. **Verify health & E2B sandbox connectivity**
   ```bash
   docker compose ps
   docker compose exec ai-service python -m services.healthcheck
   docker compose exec ai-service python check_sandbox.py
   ```

4. **Run a CLI experiment (optional)**
   ```bash
   docker compose exec -it ai-service python run_graph.py examples/sample_churn.csv "Predict customer churn"
   ```

5. **Resume an interrupted or failed thread**
   ```bash
   docker compose exec -it pipemind python run_graph.py examples/sample_churn.csv "Predict customer churn" --thread <thread_id>
   ```

6. **Stop or rebuild**
   ```bash
   docker compose down
   docker compose up --build -d
   ```

---

## Local Python Installation (Without Docker)

**Windows PowerShell**
```powershell
python -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install --upgrade pip
pip install -r requirements.txt
Copy-Item .env.example .env
```

**macOS / Linux**
```bash
python3 -m venv .venv
source .venv/bin/activate
python -m pip install --upgrade pip
pip install -r requirements.txt
cp .env.example .env
```

Validate configuration, verify E2B, and run:
```bash
python run_graph.py --validate-config
python check_sandbox.py
python run_graph.py examples/sample_churn.csv "Predict customer churn"
```

---

## Optional Monitoring (Prometheus + Grafana)

Start the optional monitoring stack while PipeMind is running:

**Windows PowerShell**
```powershell
Copy-Item monitoring\.env.example monitoring\.env
docker compose --env-file monitoring\.env -f monitoring/docker-compose.yml up -d
```

**macOS / Linux**
```bash
cp monitoring/.env.example monitoring/.env
docker compose --env-file monitoring/.env -f monitoring/docker-compose.yml up -d
```

- Grafana: `http://localhost:3000`
- Prometheus: `http://localhost:9090`
- PipeMind Metrics: `http://localhost:8000/metrics`

---

## Exported Artifact Structure

Approved final models are exported to `outputs/<experiment_id>/artifacts/final_model/`:

- `model.pkl` — Fitted scikit-learn `Pipeline` (includes preprocessing + estimator)
- `manifest.json` — Model identity, metrics, `model_sha256`, `selected_features`, and Python/ML library versions
- `model_config.json` — Algorithm, hyperparameters, target column, and feature list
- `preprocessing_config.json` — Column-level preprocessing steps
- `results.json` — Training, validation, and held-out test metrics
- `README.txt` — Inference handoff instructions

Reports are saved to `outputs/reports/<run_id>/` (`<run_id>_report.md` and `<run_id>_report.pdf`).

---

## Testing

Install development dependencies (`pip install -r requirements-dev.txt`), then run:

```bash
# Offline unit, security, artifact, and full LangGraph workflow tests
python -m pytest -m "not e2b and not llm" -v

# All tests (skips e2b/llm tests cleanly when credentials are unset)
python -m pytest -v
```

---

## Documentation

- [Project Audit](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/PROJECT_AUDIT.md)
- [Architecture](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/ARCHITECTURE.md)
- [Production Deployment Guide](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/DEPLOYMENT.md)
- [AWS EC2 / RDS / S3 Guide](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/AWS_MIGRATION.md)
- [Environment Reference](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/ENVIRONMENT_REFERENCE.md)
- [Operations Runbook](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/OPERATIONS_RUNBOOK.md)
- [Disaster Recovery](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/DISASTER_RECOVERY.md)
- [Local Deployment Guide](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/LOCAL_DEPLOYMENT.md)
- [E2B Sandbox Deployment](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/E2B_DEPLOYMENT.md)
- [Configuration Reference](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/CONFIGURATION.md)
- [Testing Guide & Report](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/TEST_REPORT.md)
- [Security Audit Report](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/SECURITY_AUDIT_REPORT.md)
- [Production Readiness Report](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/PRODUCTION_READINESS_REPORT.md)
- [Troubleshooting](file:///c:/Users/ahmed/OneDrive/Desktop/PipeMind/docs/TROUBLESHOOTING.md)
