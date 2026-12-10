import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../models/models.dart';
import '../platform/files.dart';
import '../widgets/common.dart';
import '../widgets/markdown_renderer.dart';
import '../widgets/mobile.dart';
import '../widgets/observability_widgets.dart';
import '../widgets/shell.dart';

class MlReportsScreen extends StatefulWidget {
  const MlReportsScreen({super.key});

  @override
  State<MlReportsScreen> createState() => _MlReportsScreenState();
}

class _MlReportsScreenState extends State<MlReportsScreen> {
  static const _services = ['All', 'AutoML', 'Chatbot', 'Forecasting', 'AnomalyDetection', 'Analytics', 'Profiling', 'Cleaning'];
  static const _statuses = ['All', 'Ready', 'Generating', 'Failed'];
  static const _dateWindows = ['All', '24h', '7d', '30d'];

  final _searchCtrl = TextEditingController();
  String _service = 'All';
  String _status = 'All';
  String _dateWindow = 'All';
  int _page = 1;
  static const int _pageSize = 15;

  bool _loading = true;
  String? _error;
  PagedResponse<MlExecutionReportSummary>? _paged;
  MlExecutionReportSummary? _selected;
  MlExecutionReportPreview? _preview;
  bool _previewLoading = false;
  String? _previewError;
  String? _busyAction;
  bool _showRawMarkdown = false;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final requested = context.read<AppState>().selectedMlReportId;
      context.read<AppState>().selectedMlReportId = null;
      _load(selectReportId: requested);
    });
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  DateTime? _fromUtcForWindow() {
    final now = DateTime.now().toUtc();
    return switch (_dateWindow) {
      '24h' => now.subtract(const Duration(hours: 24)),
      '7d' => now.subtract(const Duration(days: 7)),
      '30d' => now.subtract(const Duration(days: 30)),
      _ => null,
    };
  }

  Future<void> _load({String? selectReportId, bool silent = false}) async {
    final s = context.read<AppState>();
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await s.api.listMlReports(
        search: _searchCtrl.text,
        serviceType: _service,
        status: _status,
        from: _fromUtcForWindow(),
        page: _page,
        pageSize: _pageSize,
      );
      if (!mounted) return;
      setState(() {
        _paged = res;
        _error = null;
      });
      final pickId = selectReportId ?? _selected?.id;
      if (pickId != null) {
        final match = res.items.where((r) => r.id == pickId).firstOrNull;
        if (match != null) {
          await _openPreview(match, silent: true);
        }
      } else if (res.items.isNotEmpty && _selected == null) {
        await _openPreview(res.items.first, silent: true);
      }
      _schedulePollIfNeeded(res.items);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _schedulePollIfNeeded(List<MlExecutionReportSummary> items) {
    _pollTimer?.cancel();
    final hasInFlight = items.any((r) => r.isGenerating) || (_selected?.isGenerating == true);
    if (hasInFlight) {
      _pollTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) _load(selectReportId: _selected?.id, silent: true);
      });
    }
  }

  Future<void> _openPreview(MlExecutionReportSummary report, {bool silent = false}) async {
    final s = context.read<AppState>();
    setState(() {
      _selected = report;
      if (!silent) _previewLoading = true;
      _previewError = null;
    });
    try {
      final prev = await s.api.getMlReportPreview(report.id);
      if (!mounted || _selected?.id != report.id) return;
      setState(() {
        _preview = prev;
        _previewError = null;
      });
    } on ApiException catch (e) {
      if (!mounted || _selected?.id != report.id) return;
      setState(() => _previewError = e.message);
    } finally {
      if (mounted) setState(() => _previewLoading = false);
    }
  }

  Future<void> _download(MlExecutionReportSummary report, String format) async {
    final s = context.read<AppState>();
    setState(() => _busyAction = '${report.id}:$format');
    try {
      final ext = format == 'markdown' ? 'md' : 'pdf';
      final safeBase = report.reportName.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
      final file = await s.api.downloadMlReport(report.id, format: format, fallbackName: '$safeBase.$ext');
      if (mounted) {
        await saveBytes(context, file.bytes, file.fileName, extensions: [ext]);
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  Future<void> _retry(MlExecutionReportSummary report) async {
    final s = context.read<AppState>();
    setState(() => _busyAction = '${report.id}:retry');
    try {
      final updated = await s.api.retryMlReport(report.id);
      if (!mounted) return;
      toast(context, 'Report regeneration & Langfuse trace sync queued.');
      await _load(selectReportId: updated.id, silent: true);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busyAction = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = ObsCanvas(child: _buildBody(context));
    return AppShell(
      breadcrumb: 'Observability',
      title: 'ML Execution Reports',
      mobile: MobileChrome(
        title: 'ML Execution Reports',
        subtitle: 'Langfuse-integrated report center',
        tabBar: true,
        actions: [
          MobileIconButton(icon: Icons.refresh_rounded, label: 'Refresh', onPressed: _loading ? null : () => _load(selectReportId: _selected?.id)),
        ],
        body: body,
      ),
      child: body,
    );
  }

  Widget _buildBody(BuildContext context) {
    final items = _paged?.items ?? const <MlExecutionReportSummary>[];
    final total = _paged?.totalCount ?? 0;
    final totalPages = total == 0 ? 1 : ((total + _pageSize - 1) ~/ _pageSize);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _headerAndFilters(),
        const SizedBox(height: 14),
        if (_error != null && _paged == null)
          ObsUnavailableNotice(title: 'Failed to load ML execution reports', message: _error!, onRetry: () => _load())
        else ...[
          ObsPanel(
            title: 'ML Execution Reports',
            subtitle: '$total report(s) · Sorted newest first · Associated with Langfuse traces & PipeMind executions',
            trailing: ObsButton(
              label: 'Refresh',
              icon: Icons.refresh_rounded,
              compact: true,
              loading: _loading,
              onPressed: _loading ? null : () => _load(selectReportId: _selected?.id),
            ),
            padding: const EdgeInsets.all(0),
            child: _loading && _paged == null
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 42),
                    child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: ObsColors.blue)),
                  )
                : items.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text(
                          'No ML execution reports match the current filters. Reports are generated automatically when AutoML, Chatbot, or analytics services complete.',
                          style: TextStyle(color: ObsColors.textMuted, fontSize: 12.5),
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _reportsTable(items),
                          _paginationBar(total, totalPages),
                        ],
                      ),
          ),
          if (_selected != null) ...[
            const SizedBox(height: 16),
            _reportViewerPanel(_selected!),
          ],
        ],
      ],
    );
  }

  Widget _headerAndFilters() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ObsColors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ObsColors.border),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 280,
            height: 34,
            child: TextField(
              controller: _searchCtrl,
              style: const TextStyle(color: ObsColors.text, fontSize: 12.5),
              onSubmitted: (_) {
                _page = 1;
                _load();
              },
              decoration: InputDecoration(
                hintText: 'Search report, execution ID, trace ID...',
                hintStyle: const TextStyle(color: ObsColors.textFaint, fontSize: 12),
                prefixIcon: const Icon(Icons.search_rounded, size: 16, color: ObsColors.textMuted),
                filled: true,
                fillColor: ObsColors.bg,
                contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: ObsColors.border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                  borderSide: const BorderSide(color: ObsColors.blue),
                ),
              ),
            ),
          ),
          _dropdownFilter('Service', _service, _services, (v) {
            setState(() {
              _service = v;
              _page = 1;
            });
            _load();
          }),
          _dropdownFilter('Status', _status, _statuses, (v) {
            setState(() {
              _status = v;
              _page = 1;
            });
            _load();
          }),
          _dropdownFilter('Date', _dateWindow, _dateWindows, (v) {
            setState(() {
              _dateWindow = v;
              _page = 1;
            });
            _load();
          }),
          ObsButton(
            label: 'Apply',
            icon: Icons.filter_list_rounded,
            compact: true,
            onPressed: () {
              _page = 1;
              _load();
            },
          ),
        ],
      ),
    );
  }

  Widget _dropdownFilter(String label, String value, List<String> items, ValueChanged<String> onChanged) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: ObsColors.bg,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: ObsColors.border),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: value,
          dropdownColor: ObsColors.surfaceAlt,
          iconEnabledColor: ObsColors.textMuted,
          style: const TextStyle(color: ObsColors.text, fontSize: 12),
          items: [
            for (final it in items)
              DropdownMenuItem(value: it, child: Text('$label: $it')),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
  }

  Widget _reportsTable(List<MlExecutionReportSummary> items) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        headingRowHeight: 34,
        dataRowMinHeight: 42,
        dataRowMaxHeight: 54,
        columnSpacing: 18,
        headingRowColor: WidgetStateProperty.all(ObsColors.surfaceAlt),
        headingTextStyle: const TextStyle(color: ObsColors.textMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.35),
        columns: const [
          DataColumn(label: Text('REPORT NAME')),
          DataColumn(label: Text('SERVICE')),
          DataColumn(label: Text('EXECUTION ID')),
          DataColumn(label: Text('LANGFUSE TRACE ID')),
          DataColumn(label: Text('STATUS')),
          DataColumn(label: Text('GENERATED AT')),
          DataColumn(label: Text('FORMAT')),
          DataColumn(label: Text('ACTIONS')),
        ],
        rows: [
          for (final r in items)
            DataRow(
              selected: _selected?.id == r.id,
              color: WidgetStateProperty.resolveWith((states) =>
                  states.contains(WidgetState.selected) ? ObsColors.blue.withValues(alpha: 0.12) : null),
              onSelectChanged: (_) => _openPreview(r),
              cells: [
                DataCell(
                  SizedBox(
                    width: 240,
                    child: Text(
                      r.reportName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: ObsColors.text, fontWeight: FontWeight.w600, fontSize: 12.5),
                    ),
                  ),
                ),
                DataCell(ObsStatusBadge(r.serviceType, status: 'info')),
                DataCell(
                  Tooltip(
                    message: r.executionId,
                    child: Text(_shortId(r.executionId), style: obsMonoStyle.copyWith(fontSize: 11.5)),
                  ),
                ),
                DataCell(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Tooltip(
                        message: r.langfuseTraceId ?? 'No trace ID',
                        child: Text(_shortId(r.langfuseTraceId), style: obsMonoStyle.copyWith(fontSize: 11.5)),
                      ),
                      if (r.langfuseTraceStatus != null) ...[
                        const SizedBox(width: 6),
                        ObsStatusBadge(r.langfuseTraceStatus!, status: r.langfuseTraceStatus!),
                      ],
                    ],
                  ),
                ),
                DataCell(ObsStatusBadge(r.status, status: r.status)),
                DataCell(Text(fmtDateTime(r.generatedAt ?? r.createdAt), style: obsMonoStyle.copyWith(fontSize: 11.5))),
                DataCell(Text(r.availableFormats.map((f) => f.toUpperCase()).join(' / '), style: obsMonoStyle.copyWith(fontSize: 11))),
                DataCell(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ObsButton(
                        label: 'Preview',
                        icon: Icons.visibility_outlined,
                        compact: true,
                        onPressed: () => _openPreview(r),
                      ),
                      const SizedBox(width: 6),
                      ObsButton(
                        label: 'PDF',
                        icon: Icons.picture_as_pdf_outlined,
                        compact: true,
                        primary: r.isReady,
                        loading: _busyAction == '${r.id}:pdf',
                        onPressed: r.isReady && _busyAction == null ? () => _download(r, 'pdf') : null,
                      ),
                      const SizedBox(width: 6),
                      ObsButton(
                        label: 'MD',
                        icon: Icons.description_outlined,
                        compact: true,
                        loading: _busyAction == '${r.id}:markdown',
                        onPressed: r.isReady && _busyAction == null ? () => _download(r, 'markdown') : null,
                      ),
                      if (r.isFailed || r.langfuseTraceStatus == 'not_found' || r.langfuseTraceStatus == 'unavailable') ...[
                        const SizedBox(width: 6),
                        ObsButton(
                          label: 'Retry',
                          icon: Icons.refresh_rounded,
                          compact: true,
                          loading: _busyAction == '${r.id}:retry',
                          onPressed: _busyAction == null ? () => _retry(r) : null,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _paginationBar(int total, int totalPages) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: const BoxDecoration(
        color: ObsColors.headerBg,
        border: Border(top: BorderSide(color: ObsColors.border)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text('Showing page $_page of $totalPages ($total total)', style: const TextStyle(color: ObsColors.textMuted, fontSize: 11.5)),
          Row(
            children: [
              ObsButton(
                label: 'Prev',
                compact: true,
                onPressed: _page > 1
                    ? () {
                        setState(() => _page--);
                        _load();
                      }
                    : null,
              ),
              const SizedBox(width: 8),
              ObsButton(
                label: 'Next',
                compact: true,
                onPressed: _paged?.hasNext == true
                    ? () {
                        setState(() => _page++);
                        _load();
                      }
                    : null,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _reportViewerPanel(MlExecutionReportSummary selected) {
    final prev = _preview;
    final structured = prev?.structuredReport;

    return ObsPanel(
      title: selected.reportName,
      subtitle: 'Service: ${selected.serviceType} · Execution: ${selected.executionId} · Langfuse Trace: ${selected.langfuseTraceId ?? 'None'}',
      trailing: Wrap(
        spacing: 8,
        runSpacing: 6,
        children: [
          ObsStatusBadge(selected.status, status: selected.status),
          ObsButton(
            label: 'Sync Trace / Retry',
            icon: Icons.sync_rounded,
            compact: true,
            loading: _busyAction == '${selected.id}:retry',
            onPressed: _busyAction == null ? () => _retry(selected) : null,
          ),
          ObsButton(
            label: 'Download PDF',
            icon: Icons.download_rounded,
            compact: true,
            primary: selected.isReady,
            loading: _busyAction == '${selected.id}:pdf',
            onPressed: selected.isReady && _busyAction == null ? () => _download(selected, 'pdf') : null,
          ),
          ObsButton(
            label: 'Download MD',
            icon: Icons.code_rounded,
            compact: true,
            loading: _busyAction == '${selected.id}:markdown',
            onPressed: selected.isReady && _busyAction == null ? () => _download(selected, 'markdown') : null,
          ),
        ],
      ),
      child: _previewLoading && prev == null
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 36),
              child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: ObsColors.blue)),
            )
          : _previewError != null
              ? ObsUnavailableNotice(title: 'Report preview error', message: _previewError!, onRetry: () => _openPreview(selected))
              : selected.isGenerating
                  ? Row(
                      children: [
                        const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: ObsColors.amberFg)),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'Report generation is in progress asynchronously. Langfuse trace data and PDF artifacts are being compiled.',
                            style: TextStyle(color: ObsColors.textMuted, fontSize: 12.5),
                          ),
                        ),
                      ],
                    )
                  : selected.isFailed
                      ? ObsUnavailableNotice(
                          title: 'Report Generation Failed',
                          message: selected.errorMessage ?? 'An unexpected error occurred while generating the report.',
                          onRetry: () => _retry(selected),
                        )
                      : structured == null
                          ? Text(
                              prev?.markdownPreview ?? 'Structured report payload is unavailable. Try regenerating the report.',
                              style: const TextStyle(color: ObsColors.textMuted, fontSize: 12.5),
                            )
                          : _structuredReportBody(structured, prev?.markdownPreview),
    );
  }

  Widget _structuredReportBody(Map<String, dynamic> r, String? markdown) {
    final es = r['executive_summary'] is Map ? Map<String, dynamic>.from(r['executive_summary'] as Map) : <String, dynamic>{};
    final ed = r['execution_details'] is Map ? Map<String, dynamic>.from(r['execution_details'] as Map) : <String, dynamic>{};
    final pm = r['performance_metrics'] is Map ? Map<String, dynamic>.from(r['performance_metrics'] as Map) : <String, dynamic>{};
    final lf = r['langfuse_observability'] is Map ? Map<String, dynamic>.from(r['langfuse_observability'] as Map) : <String, dynamic>{};
    final sr = r['service_results'] is Map ? Map<String, dynamic>.from(r['service_results'] as Map) : <String, dynamic>{};
    final service = (es['service_name'] ?? r['service_type'] ?? '').toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Executive Summary
        _viewerSection('1. Executive Summary', [
          Wrap(
            spacing: 24,
            runSpacing: 10,
            children: [
              _kv('Service', service),
              _kv('Execution ID', '${es['execution_id'] ?? '—'}', mono: true),
              _kv('Status', '${es['execution_status'] ?? '—'}'),
              _kv('Start Time', '${es['start_time'] ?? 'Not recorded'}', mono: true),
              _kv('Completion Time', '${es['completion_time'] ?? 'Not recorded'}', mono: true),
              _kv('Duration', '${es['total_duration_display'] ?? 'Not recorded'}'),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: ObsColors.surfaceAlt, borderRadius: BorderRadius.circular(4), border: Border.all(color: ObsColors.border)),
            child: Text('${es['high_level_outcome'] ?? ''}', style: const TextStyle(color: ObsColors.textSecondary, fontSize: 12.5)),
          ),
        ]),
        const SizedBox(height: 12),

        // 2. Execution Details & 3. Performance Metrics
        LayoutBuilder(
          builder: (context, c) {
            final twoCol = c.maxWidth >= 900;
            final w = twoCol ? (c.maxWidth - 12) / 2 : c.maxWidth;
            final ds = ed['dataset'] is Map ? Map<String, dynamic>.from(ed['dataset'] as Map) : null;
            final cfg = ed['configuration'] is Map ? Map<String, dynamic>.from(ed['configuration'] as Map) : <String, dynamic>{};
            final errs = (ed['errors_and_warnings'] as List? ?? []).map((e) => e.toString()).toList();
            final tok = pm['token_consumption'] is Map ? Map<String, dynamic>.from(pm['token_consumption'] as Map) : <String, dynamic>{};
            final modPerf = pm['model_performance'] is Map ? Map<String, dynamic>.from(pm['model_performance'] as Map) : null;

            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: w,
                  child: _viewerSection('2. Execution Details', [
                    if (ds != null) ...[
                      _kv('Dataset', '${ds['name']} (${ds['original_file_name']}) · ${ds['row_count']}×${ds['column_count']}'),
                      const SizedBox(height: 6),
                    ],
                    if (cfg.isNotEmpty)
                      Wrap(
                        spacing: 16,
                        runSpacing: 6,
                        children: [
                          for (final e in cfg.entries.take(8))
                            _kv(e.key, e.value is List ? (e.value as List).join(', ') : '${e.value ?? 'Not available'}'),
                        ],
                      ),
                    if (errs.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      for (final err in errs)
                        Text('• $err', style: const TextStyle(color: ObsColors.amberFg, fontSize: 12)),
                    ] else
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text('No errors or warnings recorded.', style: TextStyle(color: ObsColors.textFaint, fontSize: 12)),
                      ),
                  ]),
                ),
                SizedBox(
                  width: w,
                  child: _viewerSection('3. Performance Metrics', [
                    Wrap(
                      spacing: 20,
                      runSpacing: 8,
                      children: [
                        _kv('Execution Duration', pm['execution_duration_ms'] != null ? '${pm['execution_duration_ms']} ms' : 'Not recorded'),
                        _kv('Total Tokens', '${tok['total_tokens'] ?? 'Not available'}'),
                        _kv('Input / Output Tokens', '${tok['input_tokens'] ?? '—'} / ${tok['output_tokens'] ?? '—'}'),
                        _kv('LLM Calls', '${pm['llm_call_count'] ?? 'Not available'}'),
                        _kv('Est. Cost (USD)', pm['cost_estimate_usd'] is num ? '\$${(pm['cost_estimate_usd'] as num).toStringAsFixed(6)}' : 'Not available'),
                        if (modPerf != null && modPerf['primary_metric'] != null)
                          _kv('${modPerf['primary_metric']}', 'Val: ${modPerf['validation_score'] ?? '—'} · Test: ${modPerf['test_score'] ?? '—'}'),
                      ],
                    ),
                  ]),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),

        // 4. Langfuse Observability
        _langfuseSection(lf),
        const SizedBox(height: 12),

        // 5. Service-Specific Results
        _serviceResultsSection(service, sr),

        if (markdown != null && markdown.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              ObsButton(
                label: _showRawMarkdown ? 'Hide Full Markdown Report' : 'View Full Markdown Report',
                icon: Icons.article_outlined,
                compact: true,
                onPressed: () => setState(() => _showRawMarkdown = !_showRawMarkdown),
              ),
            ],
          ),
          if (_showRawMarkdown) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: ObsColors.surfaceAlt,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: ObsColors.border),
              ),
              child: MarkdownRenderer(markdown, textColor: ObsColors.textSecondary, fontSize: 13),
            ),
          ],
        ],
      ],
    );
  }

  Widget _langfuseSection(Map<String, dynamic> lf) {
    final obs = (lf['observations'] as List? ?? []).whereType<Map>().toList();
    final traceStatus = (lf['trace_status'] ?? 'unavailable').toString();
    final models = (lf['models'] as List? ?? []).map((e) => e.toString()).toList();
    final tok = lf['token_usage'] is Map ? Map<String, dynamic>.from(lf['token_usage'] as Map) : <String, dynamic>{};

    return _viewerSection(
      '4. Langfuse Observability',
      [
        Wrap(
          spacing: 18,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _kv('Trace ID', '${lf['trace_id'] ?? 'Not assigned'}', mono: true),
            _kv('Session ID', '${lf['session_id'] ?? '—'}', mono: true),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Trace Status', style: TextStyle(color: ObsColors.textFaint, fontSize: 10.5)),
                const SizedBox(height: 2),
                ObsStatusBadge(traceStatus.toUpperCase(), status: traceStatus),
              ],
            ),
            _kv('Models', models.isEmpty ? 'Not recorded' : models.join(', ')),
            _kv('Tokens', '${tok['total_tokens'] ?? 0}'),
          ],
        ),
        if (lf['message'] != null) ...[
          const SizedBox(height: 8),
          Text('${lf['message']}', style: const TextStyle(color: ObsColors.textMuted, fontSize: 12)),
        ],
        if (obs.isNotEmpty) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 30,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 42,
              columnSpacing: 16,
              headingTextStyle: const TextStyle(color: ObsColors.textMuted, fontSize: 10.5, fontWeight: FontWeight.w700),
              dataTextStyle: obsMonoStyle.copyWith(fontSize: 11),
              columns: const [
                DataColumn(label: Text('OBSERVATION / SPAN')),
                DataColumn(label: Text('TYPE')),
                DataColumn(label: Text('MODEL')),
                DataColumn(label: Text('LATENCY')),
                DataColumn(label: Text('TOKENS')),
                DataColumn(label: Text('LEVEL')),
              ],
              rows: [
                for (final o in obs.take(30))
                  DataRow(cells: [
                    DataCell(Text('${'  ' * ((o['depth'] as num?)?.toInt() ?? 0)}${o['name'] ?? 'span'}', style: const TextStyle(color: ObsColors.text, fontSize: 11.5))),
                    DataCell(Text('${o['type'] ?? 'span'}')),
                    DataCell(Text('${o['model'] ?? '—'}')),
                    DataCell(Text(o['latency_ms'] is num ? '${(o['latency_ms'] as num).toStringAsFixed(1)} ms' : '—')),
                    DataCell(Text('${(o['usage'] is Map ? (o['usage'] as Map)['total_tokens'] : null) ?? '—'}')),
                    DataCell(ObsStatusBadge('${o['level'] ?? 'DEFAULT'}', status: '${o['level']}'.toLowerCase() == 'error' ? 'error' : 'healthy')),
                  ]),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _serviceResultsSection(String service, Map<String, dynamic> sr) {
    if (service.toLowerCase() == 'automl') {
      final comp = (sr['model_comparison'] as List? ?? []).whereType<Map>().toList();
      final evalMetrics = sr['evaluation_metrics'] is Map ? Map<String, dynamic>.from(sr['evaluation_metrics'] as Map) : <String, dynamic>{};
      return _viewerSection('5. AutoML Results', [
        Wrap(
          spacing: 20,
          runSpacing: 8,
          children: [
            _kv('Best Model', '${sr['best_model_name'] ?? 'Not available'}'),
            _kv('Selected Algorithm', '${sr['selected_algorithm'] ?? 'Not available'}'),
            _kv('Critic Verdict', '${sr['critic_verdict'] ?? 'Not recorded'}'),
            _kv('Artifact Ref', '${sr['artifact_reference'] ?? 'Not available'}', mono: true),
          ],
        ),
        if (comp.isNotEmpty) ...[
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              headingRowHeight: 30,
              dataRowMinHeight: 32,
              dataRowMaxHeight: 40,
              columnSpacing: 18,
              headingTextStyle: const TextStyle(color: ObsColors.textMuted, fontSize: 10.5, fontWeight: FontWeight.w700),
              dataTextStyle: obsMonoStyle.copyWith(fontSize: 11.5),
              columns: const [
                DataColumn(label: Text('MODEL')),
                DataColumn(label: Text('ALGORITHM')),
                DataColumn(label: Text('PRIMARY SCORE')),
                DataColumn(label: Text('SELECTED')),
              ],
              rows: [
                for (final m in comp)
                  DataRow(cells: [
                    DataCell(Text('${m['model_name'] ?? '—'}', style: const TextStyle(color: ObsColors.text, fontWeight: FontWeight.w600))),
                    DataCell(Text('${m['algorithm'] ?? '—'}')),
                    DataCell(Text(m['primary_score'] is num ? (m['primary_score'] as num).toStringAsFixed(4) : '—')),
                    DataCell(ObsStatusBadge(m['is_selected'] == true ? 'SELECTED' : 'CANDIDATE', status: m['is_selected'] == true ? 'healthy' : 'neutral')),
                  ]),
              ],
            ),
          ),
        ],
        if (evalMetrics.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 16,
            runSpacing: 6,
            children: [
              for (final e in evalMetrics.entries)
                if (e.value is num) _kv(e.key, (e.value as num).toStringAsFixed(4)),
            ],
          ),
        ],
      ]);
    }

    if (service.toLowerCase() == 'chatbot') {
      return _viewerSection('5. Chatbot Execution Results', [
        _kv('Conversation', '${sr['conversation_title'] ?? 'Copilot Session'}'),
        const SizedBox(height: 8),
        _kv('User Query', '${sr['user_query'] ?? 'Not recorded'}'),
        const SizedBox(height: 8),
        const Text('Assistant Response', style: TextStyle(color: ObsColors.textFaint, fontSize: 10.5)),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: ObsColors.bg, borderRadius: BorderRadius.circular(4), border: Border.all(color: ObsColors.border)),
          child: MarkdownRenderer('${sr['assistant_response'] ?? 'Not recorded'}', textColor: ObsColors.textSecondary, fontSize: 13),
        ),
      ]);
    }

    return _viewerSection('5. $service Results', [
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: ObsColors.bg, borderRadius: BorderRadius.circular(4), border: Border.all(color: ObsColors.border)),
        child: SelectableText(
          const JsonEncoder.withIndent('  ').convert(sr),
          style: obsMonoStyle.copyWith(fontSize: 11.5),
        ),
      ),
    ]);
  }

  Widget _viewerSection(String title, List<Widget> children) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: ObsColors.surfaceAlt.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: ObsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(color: ObsColors.infoFg, fontSize: 12.5, fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          ...children,
        ],
      ),
    );
  }

  Widget _kv(String label, String value, {bool mono = false}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: ObsColors.textFaint, fontSize: 10.5)),
        const SizedBox(height: 2),
        SelectableText(
          value,
          style: mono
              ? obsMonoStyle.copyWith(fontSize: 12, color: ObsColors.text)
              : const TextStyle(color: ObsColors.text, fontSize: 12.5, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  static String _shortId(String? id) {
    if (id == null || id.isEmpty) return '—';
    return id.length <= 12 ? id : '${id.substring(0, 8)}…${id.substring(id.length - 4)}';
  }
}
