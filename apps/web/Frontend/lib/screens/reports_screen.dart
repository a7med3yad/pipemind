import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/dashboard_engine.dart';
import '../core/format.dart';
import '../core/modules.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../platform/files.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';
import 'copilot_screen.dart' show RichAnswer;

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  List<Report> _reports = [];
  Report? _selected;
  bool _loading = true;
  String? _error;
  bool _generating = false;
  String? _busy;

  // Content of the selected report (from GET /reports/{id}/download).
  String? _aiText;
  String? _html;
  bool _contentLoading = false;
  String? _contentError;
  DashboardData? _dash;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? select}) async {
    final s = context.read<AppState>();
    final id = s.currentDatasetId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _reports = id == null ? await s.api.listAllReports() : await s.api.listReports(id);
      final pick = select != null ? _reports.where((r) => r.id == select).firstOrNull : (_reports.isNotEmpty ? _reports.first : null);
      if (pick != null) {
        _select(pick);
      } else {
        _selected = null;
      }
      _loadDashboard();
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadDashboard() async {
    final s = context.read<AppState>();
    final d = s.currentDataset;
    if (d == null) return;
    if (s.dashboards[d.id] != null) {
      setState(() => _dash = s.dashboards[d.id]);
      return;
    }
    final mapping = s.mappingFor(d.id);
    if (mapping == null) return;
    try {
      final data = await DashboardEngine(s.api, d, s.moduleOf(d), mapping, s.currency).build();
      s.dashboards[d.id] = data;
      if (mounted) setState(() => _dash = data);
    } on ApiException {
      // KPI strip simply stays hidden.
    }
  }

  Future<void> _select(Report r) async {
    final s = context.read<AppState>();
    setState(() {
      _selected = r;
      _aiText = null;
      _html = null;
      _contentError = null;
    });
    try {
      final fresh = await s.api.getReport(r.id);
      if (!mounted || _selected?.id != r.id) return;
      setState(() => _selected = fresh);
      if (fresh.status != 'Completed') return;
      setState(() => _contentLoading = true);
      final f = await s.api.downloadReport(fresh.id, '${fresh.title}.html');
      final html = utf8.decode(f.bytes, allowMalformed: true);
      if (!mounted || _selected?.id != r.id) return;
      setState(() {
        _html = html;
        _aiText = _extractAi(html);
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _contentError = e.message);
    } finally {
      if (mounted) setState(() => _contentLoading = false);
    }
  }

  /// Pulls the "AI Analysis" section out of the generated HTML report.
  static String? _extractAi(String html) {
    final m = RegExp(r'<h2>AI Analysis</h2>\s*<div>(.*?)</div>\s*</div>', dotAll: true).firstMatch(html);
    if (m == null) return null;
    var t = m.group(1)!.replaceAll(RegExp(r'<br\s*/?>'), '\n');
    t = t.replaceAll(RegExp(r'<[^>]+>'), '');
    t = t
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAllMapped(RegExp(r'&#(\d+);'), (x) => String.fromCharCode(int.parse(x.group(1)!)))
        .replaceAll('&amp;', '&');
    // The API stores the AI service's raw JSON ({"response": "..."}).
    try {
      final j = jsonDecode(t);
      if (j is Map && j['response'] != null) return j['response'].toString().trim();
    } catch (_) {}
    return t.trim();
  }

  Future<void> _generate() async {
    final s = context.read<AppState>();
    final d = s.currentDataset;
    if (d == null) return;
    final z = context.z;
    final title = TextEditingController(text: '${fmtDate(DateTime.now())} ${s.moduleOf(d).label} performance');
    final desc = TextEditingController();
    var format = 'Html';
    var anomalies = true;
    var ai = true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text('Generate report', style: heading(20, color: z.text)),
          content: SizedBox(
            width: 460,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ZTextField(label: 'Title', controller: title),
              const SizedBox(height: 14),
              ZTextField(label: 'Description (optional)', controller: desc, maxLines: 3),
              const SizedBox(height: 14),
              ZSelect<String>(label: 'Format', value: format, items: const ['Html', 'Json'], width: double.infinity, onChanged: (v) => set(() => format = v)),
              const SizedBox(height: 6),
              ToggleRow(title: 'Include outlier analysis', subtitle: 'Uses the latest anomaly detection result', value: anomalies, onChanged: (v) => set(() => anomalies = v)),
              ToggleRow(title: 'Include AI recommendations', subtitle: 'Written by the Copilot from calculated results', value: ai, onChanged: (v) => set(() => ai = v)),
            ]),
          ),
          actions: [
            ZButton(label: 'Cancel', style: ZButtonStyle.secondary, height: 40, onPressed: () => Navigator.pop(ctx, false)),
            ZButton(label: 'Generate', height: 40, onPressed: () => Navigator.pop(ctx, true)),
          ],
        ),
      ),
    );
    if (ok != true || title.text.trim().isEmpty) return;
    setState(() => _generating = true);
    try {
      final r = await s.api.createReport(
        d.id,
        title: title.text.trim(),
        description: desc.text.trim().isEmpty ? null : desc.text.trim(),
        format: format,
        includeAnomalies: anomalies,
        includeAiInsights: ai,
      );
      if (mounted) toast(context, r.status == 'Failed' ? (r.errorMessage ?? 'Report generation failed.') : 'Report generated.', error: r.status == 'Failed');
      await _load(select: r.id);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _generating = false);
    }
  }

  Future<void> _openInBrowser(Report r) async {
    final s = context.read<AppState>();
    setState(() => _busy = 'open');
    try {
      final f = await s.api.downloadReport(r.id, '${r.title}.html');
      await openHtmlDocument(f.bytes, r.id);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _save(Report r, {bool pdf = false}) async {
    final s = context.read<AppState>();
    setState(() => _busy = pdf ? 'pdf' : 'save');
    try {
      final f = pdf
          ? await s.api.downloadReportPdf(r.id, '${r.title}.pdf')
          : await s.api.downloadReport(r.id, '${r.title}.html');
      if (mounted) await saveBytes(context, f.bytes, f.fileName, extensions: [pdf ? 'pdf' : 'html']);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _delete(Report r) async {
    final s = context.read<AppState>();
    final ok = await confirm(context, title: 'Delete report?', message: '“${r.title}” will be permanently deleted.', confirmLabel: 'Delete', danger: true);
    if (!ok) return;
    try {
      await s.api.deleteReport(r.id);
      if (mounted) toast(context, 'Report deleted.');
      await _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return AppShell(
      breadcrumb: 'Insights / Reports',
      title: 'Reports & recommendations',
      actions: [ZButton(label: 'Generate report', icon: Icons.auto_awesome_outlined, loading: _generating, onPressed: s.currentDataset == null ? null : _generate)],
      mobile: MobileChrome(
        title: _selected?.title ?? 'Reports',
        subtitle: _selected == null ? s.currentDataset?.originalFileName : 'Auto-generated report · ${fmtDate(_selected!.generatedAt ?? _selected!.createdAt)}',
        leading: MobileLeading.back,
        onLeading: () => s.go(AppRoute.settings),
        actions: [MobileIconButton(icon: Icons.history_rounded, label: 'All reports', onPressed: s.currentDataset == null ? null : () => _reportsSheet(context))],
        body: _mobileBody(context, s),
        bottomBar: s.currentDataset == null
            ? null
            : (_selected?.status == 'Completed'
                ? Row(children: [
                    Expanded(child: MobileButton(label: 'Save HTML', style: ZButtonStyle.outline, loading: _busy == 'save', onPressed: _busy == null ? () => _save(_selected!) : null)),
                    const SizedBox(width: 10),
                    Expanded(child: MobileButton(label: 'Open report', loading: _busy == 'open', onPressed: _busy == null ? () => _openInBrowser(_selected!) : null)),
                  ])
                : MobileButton(label: 'Generate report', loading: _generating, onPressed: _generate)),
      ),
      child: _body(context, s),
    );
  }

  // ───────── Phone layout (design: MobileReports) ─────────

  void _reportsSheet(BuildContext context) {
    showMobileSheet(
      context,
      title: 'Reports',
      subtitle: context.read<AppState>().currentDataset?.originalFileName,
      builder: (ctx) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        MobileButton(
          label: 'Generate a new report',
          icon: Icons.auto_awesome_outlined,
          onPressed: () {
            Navigator.pop(ctx);
            _generate();
          },
        ),
        const SizedBox(height: 8),
        if (_reports.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('No reports for this dataset yet.', style: TextStyle(color: ctx.z.textMuted))),
        for (final r in _reports)
          MobileListRow(
            title: r.title,
            subtitle: '${r.format.toUpperCase()} · ${fmtRelative(r.generatedAt ?? r.createdAt)}',
            trailing: Pill(r.status, tone: switch (r.status) { 'Completed' => Tone.success, 'Failed' => Tone.error, _ => Tone.warn }),
            onTap: () {
              Navigator.pop(ctx);
              _select(r);
            },
          ),
      ]),
    );
  }

  Widget _mobileBody(BuildContext context, AppState s) {
    if (s.currentDatasetId == null) return const NoDatasetState(message: 'Reports are generated per dataset. Open a dataset from Home or upload one.');
    if (_loading && _reports.isEmpty) return const LoadingBox(label: 'Loading reports…', height: 300);
    if (_error != null) return ErrorBanner(_error!, onRetry: _load);
    final z = context.z;
    final r = _selected;
    if (r == null) {
      return const EmptyState(icon: Icons.description_outlined, title: 'No reports yet', message: 'Generate a report to get AI recommendations based on this dataset’s calculated results.');
    }
    final kpis = _dash?.kpis.where((k) => k.available).take(4).toList() ?? [];
    final children = <Widget>[
      if (kpis.isNotEmpty) MobileGrid(children: [for (final k in kpis) MobileKpiTile(label: k.label, value: '${k.value}${k.suffix}', delta: k.delta, deltaUp: k.deltaUp, caption: k.caption)]),
      if (r.description != null && r.description!.isNotEmpty) Text(r.description!, style: TextStyle(color: z.textSecondary, fontSize: 15, height: 1.6)),
      if (r.status == 'Pending' || r.status == 'Generating')
        Row(children: [
          const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Expanded(child: Text('The report is being generated…', style: TextStyle(color: z.textMuted))),
          ZLink('Refresh', onTap: () => _select(r)),
        ])
      else if (r.status == 'Failed')
        ErrorBanner(r.errorMessage ?? 'Report generation failed.')
      else if (_contentLoading)
        const LoadingBox(label: 'Loading report…', height: 160)
      else if (_contentError != null)
        ErrorBanner(_contentError!, onRetry: () => _select(r))
      else
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('AI recommendations', style: TextStyle(color: z.text, fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          if (_aiText == null || _aiText!.isEmpty)
            Text('This report was generated without AI recommendations. Open it to see the dataset overview.', style: TextStyle(color: z.textMuted, fontSize: 14))
          else
            RichAnswer(_aiText!),
        ]),
      Text('Figures come from the analytics engine. Recommendations are AI suggestions — review before acting.', style: TextStyle(color: z.textMuted, fontSize: 12, height: 1.5)),
      Align(alignment: Alignment.centerLeft, child: ZButton(label: 'Delete report', style: ZButtonStyle.ghost, height: 40, onPressed: () => _delete(r))),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 16), children[i]],
    ]);
  }

  Widget _body(BuildContext context, AppState s) {
    if (s.currentDatasetId == null) return const NoDatasetState(message: 'Reports are generated per dataset. Open a dataset from Home or upload one.');
    if (_loading && _reports.isEmpty) return const LoadingBox(label: 'Loading reports…', height: 400);
    if (_error != null) return PageBody(children: [ErrorBanner(_error!, onRetry: _load)]);
    return PageBody(children: [
      LayoutBuilder(builder: (context, c) {
        final article = _selected == null ? _emptyArticle(context) : _article(context, s, _selected!);
        final list = _history(context);
        if (c.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [list, const SizedBox(height: 20), article]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: article), const SizedBox(width: 24), SizedBox(width: 320, child: list)]);
      }),
    ]);
  }

  Widget _emptyArticle(BuildContext context) => ZCard(
        child: EmptyState(
          icon: Icons.description_outlined,
          title: 'No reports yet',
          message: 'Generate a report to get an executive summary and AI recommendations for this dataset.',
          action: ZButton(label: 'Generate report', loading: _generating, onPressed: _generate),
        ),
      );

  Widget _history(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('Report history', size: 16, trailing: IconButton(tooltip: 'Refresh', onPressed: _load, icon: Icon(Icons.refresh_rounded, size: 18, color: z.textMuted))),
        const SizedBox(height: 4),
        const DatasetPicker(),
        const SizedBox(height: 12),
        if (_reports.isEmpty) Text('No reports for this dataset.', style: TextStyle(color: z.textMuted, fontSize: 13)),
        for (final r in _reports)
          Material(
            color: _selected?.id == r.id ? z.brandSoft : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _select(r),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                      Text('${r.format.toUpperCase()} · ${fmtRelative(r.generatedAt ?? r.createdAt)}', style: TextStyle(color: z.textMuted, fontSize: 12)),
                    ]),
                  ),
                  Pill(r.status, tone: switch (r.status) { 'Completed' => Tone.success, 'Failed' => Tone.error, _ => Tone.warn }),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _article(BuildContext context, AppState s, Report r) {
    final z = context.z;
    final d = s.currentDataset;
    final module = d == null ? s.module : s.moduleOf(d);
    final dash = _dash;
    return ZCard(
      padding: const EdgeInsets.symmetric(horizontal: 44, vertical: 36),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${module.label.toUpperCase()} ANALYTICS · AUTO-GENERATED', style: TextStyle(color: module.accent, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
        const SizedBox(height: 8),
        Text(r.title, style: heading(30, color: z.text)),
        const SizedBox(height: 6),
        Text(
          '${d?.originalFileName ?? ''} · ${fmtInt(d?.rowCount)} rows · generated ${fmtDate(r.generatedAt ?? r.createdAt)}',
          style: TextStyle(color: z.textMuted, fontSize: 13.5),
        ),
        if (r.description != null && r.description!.isNotEmpty) ...[const SizedBox(height: 10), Text(r.description!, style: TextStyle(color: z.textSecondary, fontSize: 14, height: 1.5))],
        const SizedBox(height: 18),
        Wrap(spacing: 10, runSpacing: 10, children: [
          ZButton(label: 'Open report', icon: Icons.open_in_new_rounded, height: 40, loading: _busy == 'open', onPressed: r.status == 'Completed' && _busy == null ? () => _openInBrowser(r) : null),
          ZButton(label: 'Save HTML', style: ZButtonStyle.secondary, icon: Icons.download_rounded, height: 40, loading: _busy == 'save', onPressed: r.status == 'Completed' && _busy == null ? () => _save(r) : null),
          ZButton(label: 'Save PDF', style: ZButtonStyle.secondary, icon: Icons.download_rounded, height: 40, loading: _busy == 'pdf', onPressed: r.status == 'Completed' && _busy == null ? () => _save(r, pdf: true) : null),
          ZButton(label: 'Delete', style: ZButtonStyle.danger, height: 40, onPressed: () => _delete(r)),
        ]),
        const SizedBox(height: 24),
        if (dash != null) ...[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(12)),
            child: Wrap(spacing: 32, runSpacing: 16, children: [
              for (final k in dash.kpis.where((k) => k.available).take(4))
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(k.label, style: TextStyle(color: z.textMuted, fontSize: 12.5)),
                  const SizedBox(height: 4),
                  Text('${k.value}${k.suffix}', style: heading(22, color: z.text)),
                  if (k.delta != null) Text(k.delta!, style: TextStyle(color: (k.deltaUp ?? true) ? z.successFg : z.errorFg, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ]),
            ]),
          ),
          const SizedBox(height: 24),
        ],
        if (r.status == 'Pending' || r.status == 'Generating')
          Row(children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Text('The report is being generated…', style: TextStyle(color: z.textMuted)),
            const SizedBox(width: 12),
            ZLink('Refresh', onTap: () => _select(r)),
          ])
        else if (r.status == 'Failed')
          ErrorBanner(r.errorMessage ?? 'Report generation failed.')
        else if (_contentLoading)
          const LoadingBox(label: 'Loading report…', height: 160)
        else if (_contentError != null)
          ErrorBanner(_contentError!, onRetry: () => _select(r))
        else ...[
          Text('AI recommendations', style: heading(20, color: z.text)),
          const SizedBox(height: 4),
          Text('Written by the Copilot from the dataset’s calculated results', style: TextStyle(color: z.textMuted, fontSize: 13)),
          const SizedBox(height: 14),
          if (_aiText == null || _aiText!.isEmpty)
            Text(
              _html == null ? 'No content.' : 'This report was generated without AI recommendations. Open the report to see the dataset overview.',
              style: TextStyle(color: z.textMuted, fontSize: 14),
            )
          else
            RichAnswer(_aiText!),
        ],
        const SizedBox(height: 28),
        Container(height: 1, color: z.border),
        const SizedBox(height: 14),
        Text(
          'Figures in this report are calculated by the PipeMind analytics engine. Recommendations are suggestions written by the AI Copilot from those figures; review them before acting.',
          style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.5),
        ),
      ]),
    );
  }
}
