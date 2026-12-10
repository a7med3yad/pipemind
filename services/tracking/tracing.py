"""Experiment tracing: ONE parent trace per Experiment, child spans per stage.

* A local recorder always runs (cheap, inspectable, used by tests and reports).
* If Langfuse keys are configured, every span is mirrored to Langfuse through
  `start_as_current_observation`, which nests children under the parent
  automatically (the LangChain CallbackHandler used by the agents attaches to
  the current span as well, so token usage / model name land under the right span).
* Tracing can never break the workflow: every backend call is guarded.
* Secrets are redacted and large payloads are truncated before leaving the process.
"""
from __future__ import annotations

import hashlib
import logging
import os
import re
import time
import uuid
from contextlib import contextmanager
from typing import Any, Iterator

log = logging.getLogger(__name__)

_SECRET_KEY = re.compile(r"(api[_-]?key|secret|token|password|authorization|credential)", re.I)
_SECRET_VALUE = re.compile(
    r"(sk-or-v1-[A-Za-z0-9_\-]{8,}|sk-lf-[A-Za-z0-9_\-]{8,}|pk-lf-[A-Za-z0-9_\-]{8,}"
    r"|sk-[A-Za-z0-9_\-]{8,}|gsk_[A-Za-z0-9_\-]{8,}|e2b_[A-Za-z0-9_\-]{8,}"
    r"|Bearer\s+[A-Za-z0-9._\-]{8,})",
    re.I,
)
MAX_STR = 2000


def sanitize(value: Any, _depth: int = 0) -> Any:
    if _depth > 6:
        return "<truncated>"
    if isinstance(value, dict):
        return {str(k): ("<redacted>" if _SECRET_KEY.search(str(k)) else sanitize(v, _depth + 1)) for k, v in value.items()}
    if isinstance(value, (list, tuple, set)):
        items = list(value)
        out = [sanitize(v, _depth + 1) for v in items[:50]]
        if len(items) > 50:
            out.append(f"<{len(items) - 50} more>")
        return out
    if isinstance(value, bytes):
        return f"<{len(value)} bytes>"
    if isinstance(value, str):
        value = _SECRET_VALUE.sub("<redacted>", value)
        return value if len(value) <= MAX_STR else value[:MAX_STR] + "…<truncated>"
    if hasattr(value, "model_dump"):
        return sanitize(value.model_dump(mode="json"), _depth + 1)
    if hasattr(value, "shape") and hasattr(value, "columns"):  # DataFrame: never log contents
        return f"<DataFrame {value.shape}>"
    return value if isinstance(value, (int, float, bool, type(None))) else str(value)[:MAX_STR]


class SpanHandle:
    def __init__(self, record: dict, lf_span: Any = None):
        self._record, self._lf = record, lf_span

    def update(self, *, output: Any = None, metadata: dict | None = None, model: str | None = None,
               provider: str | None = None, usage: dict | None = None, error: str | None = None) -> None:
        r = self._record
        if output is not None:
            r["output"] = sanitize(output)
        if metadata:
            r["metadata"].update(sanitize(metadata))
        if model:
            r["metadata"]["model"] = model
        if provider:
            r["metadata"]["provider"] = provider
        if usage:
            r["metadata"]["usage"] = sanitize(usage)
        if error:
            r["status"], r["error"] = "error", sanitize(error)
        if self._lf is not None:
            try:
                kw: dict[str, Any] = {}
                if output is not None: kw["output"] = r["output"]
                if metadata or model or provider: kw["metadata"] = r["metadata"]
                if model: kw["model"] = model
                if usage: kw["usage_details"] = {k: int(v) for k, v in usage.items() if isinstance(v, (int, float))}
                if error: kw.update(level="ERROR", status_message=r["error"])
                if kw: self._lf.update(**kw)
            except Exception:
                pass


def compute_trace_id(seed: str) -> str:
    """Return a deterministic 32-char lowercase hex Langfuse trace ID for a given seed."""
    return hashlib.sha256(seed.encode("utf-8")).digest()[:16].hex()


def _is_langfuse_configured() -> bool:
    return bool(os.getenv("LANGFUSE_PUBLIC_KEY", "").strip() and os.getenv("LANGFUSE_SECRET_KEY", "").strip())


class Tracer:
    def __init__(self, *, experiment_id: str, run_id: str | None = None, session_id: str | None = None, use_langfuse: bool | None = None):
        self.experiment_id = experiment_id
        self.run_id = run_id or experiment_id
        self.session_id = session_id or self.run_id
        self.records: list[dict] = []
        self._stack: list[str] = []
        self._lf = None
        if use_langfuse is None:
            use_langfuse = _is_langfuse_configured()
        if use_langfuse:
            try:
                from langfuse import get_client
                self._lf = get_client()
            except Exception:
                self._lf = None
        if self._lf is not None:
            try:
                self.trace_id = str(self._lf.create_trace_id(seed=self.experiment_id))
            except Exception:
                self.trace_id = compute_trace_id(self.experiment_id)
        else:
            self.trace_id = compute_trace_id(self.experiment_id)

    @contextmanager
    def span(self, name: str, *, kind: str = "span", input: Any = None, metadata: dict | None = None) -> Iterator[SpanHandle]:
        rec = {
            "id": uuid.uuid4().hex[:12], "parent_id": self._stack[-1] if self._stack else None,
            "trace_id": self.trace_id,
            "name": name, "kind": kind, "status": "ok", "error": None,
            "metadata": {"experiment_id": self.experiment_id, "run_id": self.run_id,
                         "session_id": self.session_id, **sanitize(metadata or {})},
            "input": sanitize(input) if input is not None else None, "output": None,
            "started_at": time.time(), "duration_s": None,
        }
        self.records.append(rec)
        self._stack.append(rec["id"])
        cm, lf_span = None, None
        if self._lf is not None:
            try:
                as_type = kind if kind in {"span", "agent", "tool", "chain", "generation"} else "span"
                kw = {}
                if rec["parent_id"] is None:
                    # Same seed => same trace id, so every stage and every resume of one Experiment lands in ONE trace.
                    kw["trace_context"] = {"trace_id": self.trace_id}
                cm = self._lf.start_as_current_observation(name=name, as_type=as_type, input=rec["input"], metadata=rec["metadata"], **kw)
                lf_span = cm.__enter__()
                if rec["parent_id"] is None:
                    # Langfuse session grouping is a trace attribute, not merely metadata.
                    update_trace = getattr(self._lf, "update_current_trace", None)
                    if callable(update_trace):
                        try:
                            update_trace(session_id=self.session_id,
                                         metadata={"experiment_id": self.experiment_id, "run_id": self.run_id})
                        except Exception:
                            pass
            except Exception:
                cm = lf_span = None
        handle = SpanHandle(rec, lf_span)
        t0 = time.perf_counter()
        try:
            yield handle
        except BaseException as exc:  # incl. LangGraph interrupts: record, never swallow
            if type(exc).__name__ not in {"GraphInterrupt", "Interrupt", "ParentCommand"}:
                handle.update(error=f"{type(exc).__name__}: {exc}")
            raise
        finally:
            rec["duration_s"] = round(time.perf_counter() - t0, 4)
            self._stack.pop()
            if cm is not None:
                try:
                    cm.__exit__(None, None, None)
                except Exception:
                    pass

    def flush(self) -> None:
        if self._lf is not None:
            try:
                self._lf.flush()
            except Exception:
                pass

    def tree(self) -> list[dict]:
        return self.records


class NullTracer(Tracer):
    def __init__(self):
        super().__init__(experiment_id="none", use_langfuse=False)


def llm_callbacks(run_name: str) -> dict:
    """LangChain `config=` for LLM calls; empty when Langfuse is not configured."""
    if not _is_langfuse_configured():
        return {}
    try:
        from langfuse.langchain import CallbackHandler
        return {"config": {"callbacks": [CallbackHandler()], "run_name": run_name}}
    except Exception:
        return {}


def extract_usage(message: Any) -> dict:
    meta = getattr(message, "usage_metadata", None)
    return dict(meta) if isinstance(meta, dict) else {}


def _usage_int(usage: dict[str, Any], *keys: str) -> int:
    for key in keys:
        val = usage.get(key)
        if isinstance(val, (int, float)) and not isinstance(val, bool):
            return int(val)
    return 0


def get_langfuse_status() -> dict[str, Any]:
    """Return safe Langfuse configuration and connectivity status without exposing credentials."""
    base_url = (os.getenv("LANGFUSE_BASE_URL") or os.getenv("LANGFUSE_HOST") or "https://cloud.langfuse.com").strip()
    if not _is_langfuse_configured():
        return {
            "configured": False,
            "reachable": False,
            "status": "not_configured",
            "base_url": base_url,
            "error": "Langfuse keys (LANGFUSE_PUBLIC_KEY / LANGFUSE_SECRET_KEY) are not configured.",
        }
    try:
        from langfuse import get_client
        client = get_client()
        ok = bool(client.auth_check())
        return {
            "configured": True,
            "reachable": ok,
            "status": "healthy" if ok else "unavailable",
            "base_url": base_url,
            "error": None if ok else "Langfuse authentication check returned false.",
        }
    except Exception as exc:
        log.warning("Langfuse health/auth check failed: %s", exc)
        return {
            "configured": True,
            "reachable": False,
            "status": "unavailable",
            "base_url": base_url,
            "error": f"{type(exc).__name__}: {exc}",
        }


def _normalize_observation(obs: Any) -> dict[str, Any]:
    """Normalize a Langfuse ObservationV2 object or dict into a sanitized report summary."""
    get = (lambda k, default=None: obs.get(k, default)) if isinstance(obs, dict) else (lambda k, default=None: getattr(obs, k, default))
    usage_raw = get("usage_details") or get("usage") or {}
    usage = usage_raw if isinstance(usage_raw, dict) else {}
    inp_tokens = _usage_int(usage, "input", "input_tokens", "prompt_tokens")
    out_tokens = _usage_int(usage, "output", "output_tokens", "completion_tokens")
    tot_tokens = _usage_int(usage, "total", "total_tokens") or (inp_tokens + out_tokens)

    latency_val = get("latency")
    latency_ms: float | None = None
    if isinstance(latency_val, (int, float)) and not isinstance(latency_val, bool):
        # Langfuse ObservationV2 latency is in seconds
        latency_ms = round(float(latency_val) * 1000.0, 2)
    else:
        st, et = get("start_time"), get("end_time")
        if st is not None and et is not None:
            try:
                latency_ms = round((et - st).total_seconds() * 1000.0, 2)
            except Exception:
                latency_ms = None

    total_cost = get("total_cost")
    cost_usd = float(total_cost) if isinstance(total_cost, (int, float)) and not isinstance(total_cost, bool) else None
    st_raw = get("start_time")
    et_raw = get("end_time")

    return {
        "id": str(get("id") or ""),
        "parent_id": str(get("parent_observation_id")) if get("parent_observation_id") else None,
        "name": str(get("name") or "unnamed"),
        "type": str(get("type") or "SPAN").lower(),
        "level": str(get("level") or "DEFAULT"),
        "status_message": sanitize(get("status_message")) if get("status_message") else None,
        "model": str(get("model")) if get("model") else None,
        "latency_ms": latency_ms,
        "usage": {
            "input_tokens": inp_tokens,
            "output_tokens": out_tokens,
            "total_tokens": tot_tokens,
        } if (inp_tokens or out_tokens or tot_tokens) else None,
        "cost_usd": cost_usd,
        "started_at": st_raw.isoformat() if hasattr(st_raw, "isoformat") else (str(st_raw) if st_raw else None),
        "ended_at": et_raw.isoformat() if hasattr(et_raw, "isoformat") else (str(et_raw) if et_raw else None),
        "metadata": sanitize(get("metadata")) if get("metadata") else {},
    }


def fetch_langfuse_trace(
    trace_id: str,
    *,
    session_id: str | None = None,
    local_spans: list[dict[str, Any]] | None = None,
) -> dict[str, Any]:
    """Fetch trace observations and LLM metrics from Langfuse with graceful fallback."""
    safe_trace_id = (trace_id or "").strip()
    local_list = list(local_spans or [])
    base_result: dict[str, Any] = {
        "trace_id": safe_trace_id,
        "session_id": session_id,
        "trace_status": "not_configured",
        "trace_url": None,
        "observations": [],
        "llm_calls": [],
        "token_usage": {"input_tokens": 0, "output_tokens": 0, "total_tokens": 0},
        "total_cost_usd": None,
        "errors": [],
        "metadata": {},
        "local_spans_count": len(local_list),
        "message": None,
    }

    if not safe_trace_id:
        base_result["trace_status"] = "not_found"
        base_result["message"] = "No Langfuse trace ID is associated with this execution."
        return base_result

    if not _is_langfuse_configured():
        base_result["trace_status"] = "not_configured"
        base_result["message"] = "Langfuse is not configured; using locally persisted execution metadata."
        return base_result

    try:
        from langfuse import get_client
        client = get_client()
        raw_observations: list[Any] = []
        for page in client.iter_observation_pages(
            trace_id=safe_trace_id,
            fields="core,basic,time,io,metadata,model,usage",
            limit=100,
            max_items=250,
        ):
            data = getattr(page, "data", None) or []
            raw_observations.extend(data)

        if not raw_observations:
            base_result["trace_status"] = "not_found"
            base_result["message"] = "Langfuse trace was not found yet (ingestion may still be in flight)."
            return base_result

        normalized = [_normalize_observation(obs) for obs in raw_observations]
        normalized.sort(key=lambda o: o.get("started_at") or "")

        total_in = sum((o["usage"]["input_tokens"] for o in normalized if o.get("usage")), 0)
        total_out = sum((o["usage"]["output_tokens"] for o in normalized if o.get("usage")), 0)
        total_tok = sum((o["usage"]["total_tokens"] for o in normalized if o.get("usage")), 0)
        costs = [o["cost_usd"] for o in normalized if isinstance(o.get("cost_usd"), (int, float))]
        total_cost = round(sum(costs), 6) if costs else None

        llm_calls = [
            {
                "id": o["id"],
                "name": o["name"],
                "model": o["model"],
                "latency_ms": o["latency_ms"],
                "usage": o["usage"],
                "cost_usd": o["cost_usd"],
                "level": o["level"],
                "status_message": o["status_message"],
            }
            for o in normalized
            if o["type"] == "generation" or o["model"] is not None or o["usage"] is not None
        ]
        errors = [
            {
                "observation_id": o["id"],
                "name": o["name"],
                "message": o["status_message"] or "Observation recorded ERROR level",
            }
            for o in normalized
            if o["level"].upper() == "ERROR"
        ]

        trace_url = None
        try:
            trace_url = client.get_trace_url(trace_id=safe_trace_id)
        except Exception:
            trace_url = None

        first_obs = raw_observations[0]
        resolved_session = session_id or getattr(first_obs, "session_id", None)
        trace_tags = getattr(first_obs, "tags", None)
        trace_name = getattr(first_obs, "trace_name", None)

        return {
            "trace_id": safe_trace_id,
            "session_id": resolved_session,
            "trace_status": "available",
            "trace_url": trace_url,
            "trace_name": trace_name,
            "tags": list(trace_tags) if trace_tags else [],
            "observations": normalized,
            "llm_calls": llm_calls,
            "token_usage": {
                "input_tokens": total_in,
                "output_tokens": total_out,
                "total_tokens": total_tok,
            },
            "total_cost_usd": total_cost,
            "errors": errors,
            "metadata": {
                "observation_count": len(normalized),
                "llm_call_count": len(llm_calls),
                "models_used": sorted({c["model"] for c in llm_calls if c.get("model")}),
            },
            "local_spans_count": len(local_list),
            "message": "Trace synchronized from Langfuse.",
        }
    except Exception as exc:
        log.warning("Failed to fetch Langfuse trace %s: %s", safe_trace_id, exc)
        base_result["trace_status"] = "unavailable"
        base_result["message"] = f"Langfuse temporarily unavailable ({type(exc).__name__}: {exc})."
        return base_result
