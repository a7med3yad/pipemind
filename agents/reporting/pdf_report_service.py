"""Adaptive Agentic_ML PDF renderer with deterministic fallback."""
from __future__ import annotations

import json
import logging
import os
from pathlib import Path
from typing import Any, Callable

from .md_to_pdf import md_to_pdf
from .pdf_agent import generate_pdf_with_plan

log = logging.getLogger(__name__)
LLMCall = Callable[[str, str], str]


class PDFReportService:
    def __init__(self, *, llm_call: LLMCall | None = None, llm_unavailable_reason: str | None = None,
                 mode: str | None = None, skill_dir: str | Path | None = None, max_attempts: int = 2):
        self.llm_call = llm_call
        self.llm_unavailable_reason = llm_unavailable_reason
        self.mode = (mode or os.getenv('PDF_AGENT_MODE', 'auto')).lower()
        self.skill_dir = Path(skill_dir) if skill_dir else Path(__file__).parent / 'skills' / 'pdf'
        self.max_attempts = max_attempts
        self.last_result: dict[str, Any] | None = None

    def _resolve_llm(self):
        if self.llm_call:
            return self.llm_call
        self.llm_unavailable_reason = self.llm_unavailable_reason or (
            'No Reporting LLM adapter was injected. Configure REPORTING_LLM_PROVIDER and '
            'REPORTING_LLM_MODEL, then initialize it through services.llm.factory.'
        )
        return None

    def render_with_result(self, markdown: str, output_path: str | Path = 'outputs/report.pdf') -> dict[str, Any]:
        path = Path(output_path)
        path.parent.mkdir(parents=True, exist_ok=True)
        mode = self.mode
        if mode not in {'auto', 'agent', 'template'}:
            raise ValueError("PDF_AGENT_MODE must be auto, agent, or template")
        llm = None if mode == 'template' else self._resolve_llm()
        if llm is None:
            reason = ('Adaptive PDF agent disabled by PDF_AGENT_MODE=template.' if mode == 'template'
                      else self.llm_unavailable_reason or 'Reporting LLM is not configured.')
            try:
                md_to_pdf(markdown, str(path))
                pdf_ok = path.is_file() and path.stat().st_size > 0
                result: dict[str, Any] = {
                    'status': 'success' if pdf_ok else 'failed',
                    'method': 'template_fallback' if pdf_ok else 'failed',
                    'pdf': str(path.resolve()) if pdf_ok else None,
                    'attempts': 0,
                    'agent_attempted': False,
                    'fallback_reason': reason,
                    'errors': [reason] if pdf_ok else [reason, 'Deterministic PDF file was empty or missing.'],
                }
                if not pdf_ok:
                    result['error'] = 'Deterministic PDF file was empty or missing.'
            except Exception as exc:
                err = f'{type(exc).__name__}: {exc}'
                log.exception('Deterministic PDF rendering failed for %s', path)
                result = {
                    'status': 'failed',
                    'method': 'failed',
                    'pdf': None,
                    'attempts': 0,
                    'agent_attempted': False,
                    'fallback_reason': reason,
                    'error': err,
                    'errors': [reason, err],
                }
        else:
            result = generate_pdf_with_plan(
                markdown, str(path), llm, str(self.skill_dir),
                max_attempts=self.max_attempts, fallback=True,
            )
            result['agent_attempted'] = True
            pdf_candidate = Path(result['pdf']) if result.get('pdf') else None
            pdf_ok = bool(pdf_candidate and pdf_candidate.is_file() and pdf_candidate.stat().st_size > 0)
            result['status'] = 'success' if pdf_ok else 'failed'
            if pdf_ok and pdf_candidate is not None:
                result['pdf'] = str(pdf_candidate.resolve())
            else:
                result['pdf'] = None
                result['error'] = '; '.join(str(e) for e in (result.get('errors') or [])) or 'PDF generation failed.'

        log_path = path.with_name(path.stem + '_pdf_log.json')
        result['pdf_log_path'] = str(log_path.resolve())
        try:
            log_path.write_text(json.dumps(result, indent=2, ensure_ascii=False, default=str), encoding='utf-8')
        except Exception as exc:
            log.warning('Could not write PDF log %s: %s', log_path, exc)
        self.last_result = result
        return result

    def render(self, markdown: str, output_path: str | Path = 'outputs/report.pdf') -> Path:
        self.render_with_result(markdown, output_path)
        return Path(output_path)
