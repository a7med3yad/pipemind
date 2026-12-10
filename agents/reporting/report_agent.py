from __future__ import annotations

from datetime import datetime, timezone
from pathlib import Path
from typing import Any

from agents.base import Agent


class ReportingAgent(Agent):
    def __init__(self, report_generator, pdf_service, output_dir: str | Path = 'reports'):
        self.report_generator = report_generator
        self.pdf_service = pdf_service
        self.output_dir = Path(output_dir)

    def run(self, *, approved_model, tracking_records, registry_records, report_context) -> dict[str, Any]:
        markdown = self.report_generator.generate(
            approved_model=approved_model,
            tracking_records=tracking_records,
            registry_records=registry_records,
            report_context=report_context,
        )
        run_id = report_context.get('run_id', 'run')
        safe = ''.join(c if c.isalnum() or c in '-_.' else '_' for c in run_id)
        report_dir = self.output_dir / safe
        report_dir.mkdir(parents=True, exist_ok=True)
        md_path = report_dir / f'{safe}_report.md'
        pdf_path = report_dir / f'{safe}_report.pdf'
        md_path.write_text(markdown, encoding='utf-8')
        created_at = datetime.now(timezone.utc).isoformat(timespec='seconds')

        pdf_res: dict[str, Any] = {}
        rendered_path: str | None = None
        pdf_error: str | None = None
        try:
            if hasattr(self.pdf_service, 'render_with_result'):
                pdf_res = dict(self.pdf_service.render_with_result(markdown, pdf_path) or {})
                if pdf_res.get('status') == 'success' and pdf_res.get('pdf'):
                    rendered_path = str(pdf_res['pdf'])
                else:
                    pdf_error = str(pdf_res.get('error') or '; '.join(pdf_res.get('errors') or []) or 'PDF generation failed.')
            else:
                rendered = self.pdf_service.render(markdown, pdf_path)
                rendered_path = str(rendered)
                pdf_res = getattr(self.pdf_service, 'last_result', None) or {}
        except Exception as exc:
            pdf_error = f'{type(exc).__name__}: {exc}'
            rendered_path = None

        pdf_file = Path(rendered_path) if rendered_path else None
        pdf_exists = bool(pdf_file and pdf_file.is_file() and pdf_file.stat().st_size > 0)
        method = str(pdf_res.get('method') or ('template_fallback' if pdf_exists else 'failed'))
        if pdf_exists:
            pdf_status = 'generated' if method == 'agent_planned' else 'fallback'
        else:
            pdf_status = 'failed'

        md_exists = md_path.is_file() and md_path.stat().st_size > 0
        return {
            'status': 'completed' if (md_exists and pdf_exists) else ('partial' if md_exists else 'failed'),
            'markdown_path': str(md_path),
            'markdown_exists': md_exists,
            'markdown_status': 'generated' if md_exists else 'failed',
            'pdf_path': str(pdf_file) if pdf_exists else None,
            'pdf_exists': pdf_exists,
            'pdf_status': pdf_status,
            'pdf_method': method,
            'pdf_error': None if pdf_exists else (pdf_error or 'PDF artifact was not produced.'),
            'fallback_reason': pdf_res.get('fallback_reason'),
            'pdf_log_path': str(pdf_res.get('pdf_log_path') or pdf_path.with_name(pdf_path.stem + '_pdf_log.json')),
            'design_plan_path': pdf_res.get('design_plan_path'),
            'analysis_path': pdf_res.get('analysis_path'),
            'created_at': created_at,
        }
