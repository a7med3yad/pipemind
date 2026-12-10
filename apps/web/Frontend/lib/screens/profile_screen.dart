import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';
import 'forecast_dialog.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  bool _loading = true;
  String? _error;
  DatasetProfile? _profile;
  QualityReport? _quality;
  DatasetSchema? _schema;
  DatasetPreview? _preview;
  List<CleaningPlan> _plans = [];
  List<DatasetVersion> _versions = [];
  AnomalyReport? _anomalies;
  Map<String, dynamic>? _metrics;
  String? _busy; // key of the action in progress

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = context.read<AppState>();
    if (s.currentDatasetId == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await s.reloadCurrentDataset();
      if (d == null) return;
      final api = s.api;
      final id = d.id;
      // Profile & quality (GET /profile, GET /quality), falling back to the detail payload.
      final results = await Future.wait<Object?>([
        _try(() => api.getProfile(id)),
        _try(() => api.getQuality(id)),
        _try(() => api.schema(id)),
        _try(() => api.preview(id)),
        _try(() => api.listCleaningPlans(id)),
        _try(() => api.versions(id)),
        _try(() => api.getAnomalies(id)),
        _try(() => api.getMetrics(id)),
      ]);
      if (!mounted) return;
      setState(() {
        _profile = (results[0] as DatasetProfile?) ?? d.profile;
        _quality = (results[1] as QualityReport?) ?? d.quality;
        _schema = results[2] as DatasetSchema?;
        _preview = results[3] as DatasetPreview?;
        _plans = (results[4] as List<CleaningPlan>?) ?? [];
        _versions = (results[5] as List<DatasetVersion>?) ?? [];
        _anomalies = results[6] as AnomalyReport?;
        _metrics = results[7] as Map<String, dynamic>?;
      });
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<T?> _try<T>(Future<T> Function() f) async {
    try {
      return await f();
    } on ApiException catch (e) {
      if (!e.isNotFound) rethrow;
      return null;
    }
  }

  Future<void> _run(String key, Future<void> Function() action, {String? success, bool reload = true}) async {
    setState(() => _busy = key);
    try {
      await action();
      if (success != null && mounted) toast(context, success);
      if (reload) await _load();
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ───────── Cleaning plans ─────────

  List<CleaningOperation> _opsFor(QualityIssue i, {String strategy = 'drop'}) {
    if (i.isDuplicates) return [CleaningOperation(type: 'remove_duplicates')];
    if (i.isMissing) return [CleaningOperation(type: 'handle_missing_values', column: i.column, strategy: strategy)];
    return [];
  }

  Future<void> _propose(String name, List<CleaningOperation> ops) async {
    final s = context.read<AppState>();
    final id = s.currentDatasetId!;
    CleaningPlan? plan;
    await _run('plan:$name', () async {
      plan = await s.api.createCleaningPlan(id, name: name, description: 'Proposed from the data quality check', operations: ops);
    }, reload: false);
    if (plan == null || !mounted) return;
    final p = await s.api.getCleaningPlan(id, plan!.id).catchError((_) => plan!);
    if (!mounted) return;
    setState(() => _plans = [p, ..._plans.where((x) => x.id != p.id)]);
    await _reviewPlan(p);
  }

  Future<void> _reviewPlan(CleaningPlan p) async {
    final z = context.z;
    final s = context.read<AppState>();
    final id = s.currentDatasetId!;
    final preview = p.preview;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(p.name, style: heading(20, color: z.text)),
        content: SizedBox(
          width: 460,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Pill(p.status, tone: _planTone(p.status)),
            const SizedBox(height: 14),
            for (final o in p.operations) Padding(padding: const EdgeInsets.only(bottom: 6), child: Text('• ${o.describe()}', style: TextStyle(color: z.textSecondary))),
            const SizedBox(height: 10),
            if (preview != null)
              Text(
                'Preview: ${fmtInt(preview['initial_rows'] as num?)} rows → ${fmtInt(preview['final_rows'] as num?)} rows (${fmtInt(preview['rows_removed'] as num?)} removed).',
                style: TextStyle(color: z.text, fontWeight: FontWeight.w600),
              )
            else
              Text('No preview was returned for this plan.', style: TextStyle(color: z.textMuted)),
            const SizedBox(height: 12),
            Text('Applying the plan creates a new dataset version. Nothing changes until you approve and apply it.', style: TextStyle(color: z.textMuted, fontSize: 13, height: 1.45)),
          ]),
        ),
        actions: [
          ZButton(label: 'Close', style: ZButtonStyle.secondary, height: 40, onPressed: () => Navigator.pop(ctx)),
          if (p.status == 'Proposed') ZButton(label: 'Reject', style: ZButtonStyle.danger, height: 40, onPressed: () => Navigator.pop(ctx, 'reject')),
          if (p.status == 'Proposed') ZButton(label: 'Approve & apply', height: 40, onPressed: () => Navigator.pop(ctx, 'approve')),
          if (p.status == 'Approved') ZButton(label: 'Apply', height: 40, onPressed: () => Navigator.pop(ctx, 'execute')),
        ],
      ),
    );
    if (action == 'reject') {
      await _run('reject:${p.id}', () => s.api.rejectCleaningPlan(id, p.id), success: 'Plan rejected.');
    } else if (action == 'approve') {
      await _run('exec:${p.id}', () async {
        await s.api.approveCleaningPlan(id, p.id);
        await s.api.executeCleaningPlan(id, p.id);
      }, success: 'Cleaning applied — a new version was created.');
    } else if (action == 'execute') {
      await _run('exec:${p.id}', () => s.api.executeCleaningPlan(id, p.id), success: 'Cleaning applied — a new version was created.');
    }
  }

  Tone _planTone(String status) => switch (status) { 'Completed' => Tone.success, 'Failed' || 'Rejected' => Tone.error, 'Approved' => Tone.brand, _ => Tone.warn };

  // ───────── Build ─────────

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final d = s.currentDataset;
    final hasSavedWorkflow = d != null && s.savedModuleOf(d) != null;
    return AppShell(
      breadcrumb: d == null ? 'Profile & quality' : 'Datasets / ${d.originalFileName}',
      title: 'Dataset profile & quality',
      actions: [
        if (d != null && _profile != null)
          ZButton(label: 'Forecast', style: ZButtonStyle.outline, onPressed: () => _forecast(s, d)),
        if (d != null)
          ZButton(
            label: 'Train AutoML Model',
            style: ZButtonStyle.outline,
            icon: Icons.science_outlined,
            onPressed: () => s.openExperiments(datasetId: d.id),
          ),
      ],
      below: hasSavedWorkflow ? const WorkflowStepper(current: 3) : null,
      mobile: MobileChrome(
        title: 'Data quality',
        subtitle: d?.originalFileName,
        leading: MobileLeading.back,
        onLeading: () => s.go(AppRoute.datasets),
        actions: [
          if (d != null && _profile != null)
            MobileIconButton(icon: Icons.timeline_rounded, label: 'Forecast', onPressed: () => _forecast(s, d)),
        ],
        body: _mobileBody(context, s, d),
        bottomBar: d == null ? null : MobileButton(
          label: hasSavedWorkflow ? 'Open saved workflow' : 'Start AutoML',
          onPressed: _profile == null ? null : () {
            if (hasSavedWorkflow) {
              s.go(AppRoute.mapping);
            } else {
              s.openExperiments(datasetId: d.id);
            }
          },
        ),
      ),
      child: _content(context, s, d),
    );
  }

  void _forecast(AppState s, Dataset d) {
    showDialog<void>(context: context, builder: (_) => ForecastDialog(api: s.api, datasetId: d.id));
  }

  Future<void> _openVersion(BuildContext context, DatasetVersion v) async {
    final s = context.read<AppState>();
    final z = context.z;
    try {
      final full = await s.api.version(s.currentDatasetId!, v.id);
      if (!context.mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Version ${full.versionNumber}', style: heading(20, color: z.text)),
          content: Text(
            '${full.changeDescription ?? 'No description'}\n\nRows: ${fmtInt(full.rowCount)}\nColumns: ${fmtInt(full.columnCount)}\nSize: ${fmtBytes(full.fileSizeBytes)}\nCreated: ${fmtDateTime(full.createdAt)}',
            style: TextStyle(color: z.textSecondary, height: 1.5),
          ),
          actions: [ZButton(label: 'Close', height: 40, onPressed: () => Navigator.pop(ctx))],
        ),
      );
    } on ApiException catch (e) {
      if (context.mounted) toast(context, e.message, error: true);
    }
  }

  // ───────── Phone layout (design: MobileProfile) ─────────

  bool _showAllColumns = false;

  Widget _mobileBody(BuildContext context, AppState s, Dataset? d) {
    if (s.currentDatasetId == null) return const NoDatasetState();
    if (_loading && _profile == null) return const LoadingBox(label: 'Loading profile…', height: 300);
    if (_error != null && d == null) return ErrorBanner(_error!, onRetry: _load);
    final z = context.z;
    final p = _profile;
    final q = _quality;
    final issues = q?.issues ?? [];
    final fixable = issues.where((i) => i.isDuplicates || i.isMissing).toList();
    final children = <Widget>[];
    Widget note(String t) => Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: Text(t, style: TextStyle(color: z.textMuted, fontSize: 13)));

    if (_loading) children.add(const LinearProgressIndicator(minHeight: 2));
    if (d != null && (d.status == 'Failed' || p == null)) {
      children.add(ErrorBanner(
        d.status == 'Failed' ? 'Profiling failed: ${d.errorMessage ?? 'the file couldn’t be read.'}' : 'The profile isn’t available yet.',
        tone: d.status == 'Failed' ? Tone.error : Tone.warn,
      ));
    }

    if (p != null) {
      final score = q?.score;
      final scoreColor = score == null ? z.textMuted : (score >= 80 ? z.successFg : (score >= 60 ? z.warnFg : z.errorFg));
      children.add(MobileCard(
        color: z.outlineBg,
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          SizedBox(
            width: 84,
            height: 84,
            child: Stack(fit: StackFit.expand, children: [
              CircularProgressIndicator(value: (score ?? 0) / 100, strokeWidth: 9, color: scoreColor, backgroundColor: z.brandSoft),
              Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(score?.toString() ?? '—', style: heading(24, color: z.text)),
                  Text('/ 100', style: TextStyle(color: z.textMuted, fontSize: 10)),
                ]),
              ),
            ]),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                score == null ? 'Quality report unavailable' : (score >= 80 ? 'Good — ready to analyze' : (score >= 60 ? 'Fair — review the issues' : 'Poor — fix issues first')),
                style: TextStyle(color: z.text, fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              Text(
                '${fmtInt(p.rowCount)} rows · ${fmtInt(p.columnCount)} columns\n${issues.length} issue${issues.length == 1 ? '' : 's'}, ${fixable.length} with a fix',
                style: TextStyle(color: z.textSecondary, fontSize: 13, height: 1.4),
              ),
            ]),
          ),
        ]),
      ));
      children.add(MobileGrid(children: [
        MobileKpiTile(label: 'Missing cells', value: fmtPct(p.missingCellPct), caption: '${p.columnsWithMissing} column${p.columnsWithMissing == 1 ? '' : 's'}'),
        MobileKpiTile(label: 'Duplicate rows', value: fmtInt(p.duplicateRows), caption: '${fmtPct(p.rowCount == 0 ? 0 : p.duplicateRows / p.rowCount * 100)} of rows'),
      ]));

      children.add(MobileListCard(
        title: issues.isEmpty ? 'No issues found' : 'Issues found',
        trailing: fixable.isEmpty
            ? null
            : ZButton(
                label: 'Fix all',
                style: ZButtonStyle.outline,
                height: 34,
                loading: _busy == 'plan:Recommended fixes',
                onPressed: _busy != null
                    ? null
                    : () => _propose('Recommended fixes', [
                          if (fixable.any((i) => i.isDuplicates)) CleaningOperation(type: 'remove_duplicates'),
                          for (final i in fixable.where((i) => i.isMissing))
                            CleaningOperation(type: 'handle_missing_values', column: i.column, strategy: (p.column(i.column)?.isNumeric ?? false) ? 'fill_median' : 'drop'),
                        ]),
              ),
        rows: [
          if (issues.isEmpty) note(q == null ? 'Run profiling to check data quality.' : 'Your data looks clean.'),
          for (final i in issues) _mobileIssue(context, i),
        ],
      ));

      final cols = _showAllColumns ? p.columns : p.columns.take(4).toList();
      children.add(MobileListCard(
        title: 'Columns (${p.columns.length})',
        action: p.columns.length > 4 ? (_showAllColumns ? 'Show less' : 'Show all') : null,
        onAction: () => setState(() => _showAllColumns = !_showAllColumns),
        rows: [
          for (final c in cols)
            MobileListRow(
              title: c.name,
              subtitle: '${_typeLabel(c)} · ${fmtPct(c.missingPercentage)} missing · ${fmtInt(c.uniqueCount)} unique',
              trailing: _columnPill(c, q),
            ),
        ],
      ));
    }

    children.add(MobileListCard(
      title: 'Cleaning plans',
      rows: [
        if (_plans.isEmpty) note('No cleaning plans yet. Fix an issue above to propose one.'),
        for (final pl in _plans.take(6))
          MobileListRow(
            title: pl.name,
            subtitle: '${pl.operations.length} operation${pl.operations.length == 1 ? '' : 's'}${pl.rowsRemoved != null ? ' · ${fmtInt(pl.rowsRemoved)} rows removed' : ''}',
            trailing: Pill(pl.status, tone: _planTone(pl.status)),
            onTap: () async {
              final fresh = await s.api.getCleaningPlan(s.currentDatasetId!, pl.id).catchError((_) => pl);
              if (mounted) await _reviewPlan(fresh);
            },
          ),
      ],
    ));

    final a = _anomalies;
    children.add(MobileListCard(
      title: a == null ? 'Outliers · not checked' : 'Outliers · ${fmtInt(a.total)} found',
      trailing: ZButton(
        label: a == null ? 'Detect' : 'Re-check',
        style: ZButtonStyle.outline,
        height: 34,
        loading: _busy == 'anomalies',
        onPressed: _busy != null
            ? null
            : () => _run('anomalies', () async {
                  final r = await s.api.detectAnomalies(s.currentDatasetId!);
                  if (mounted) setState(() => _anomalies = r);
                }, reload: false),
      ),
      rows: [
        if (a != null && a.items.isEmpty) note('No outliers in numeric columns.'),
        if (a == null) const SizedBox(height: 8),
        for (final i in (a?.items ?? <AnomalyItem>[]).take(6))
          MobileListRow(
            title: i.column,
            subtitle: i.type.replaceAll('_', ' ') + (i.details['lower_bound'] != null ? ' · expected ${fmtNum(i.details['lower_bound'] as num?)} – ${fmtNum(i.details['upper_bound'] as num?)}' : ''),
            trailing: Pill('${fmtInt(i.count)} rows', tone: Tone.warn),
          ),
      ],
    ));

    children.add(MobileListCard(
      title: 'Versions',
      rows: [
        if (_versions.isEmpty) note('No versions recorded.'),
        for (final v in _versions.take(6))
          MobileListRow(
            leading: Text('v${v.versionNumber}', style: TextStyle(color: z.text, fontSize: 13, fontWeight: FontWeight.w700)),
            title: v.changeDescription ?? 'Version ${v.versionNumber}',
            subtitle: '${v.rowCount != null ? '${fmtInt(v.rowCount)} rows · ' : ''}${fmtBytes(v.fileSizeBytes)} · ${fmtRelative(v.createdAt)}',
            chevron: true,
            onTap: () => _openVersion(context, v),
          ),
      ],
    ));

    if (d != null) {
      Widget icon(IconData i, [Color? c]) => Icon(i, size: 20, color: c ?? z.textSecondary);
      children.add(MobileListCard(title: 'File', rows: [
        MobileListRow(
          leading: icon(Icons.refresh_rounded),
          title: _busy == 'profile' ? 'Re-running profiling…' : 'Re-run profiling',
          onTap: _busy != null ? null : () => _run('profile', () => s.api.runProfile(d.id), success: 'Profile refreshed.'),
        ),
        MobileListRow(
          leading: icon(Icons.restart_alt_rounded),
          title: _busy == 'reprocess' ? 'Reprocessing…' : 'Reprocess file',
          onTap: _busy != null ? null : () => _run('reprocess', () => s.api.reprocess(d.id), success: 'Reprocessing finished.'),
        ),
        MobileListRow(
          leading: icon(Icons.download_rounded),
          title: _busy == 'download' ? 'Downloading…' : 'Download file',
          onTap: _busy != null
              ? null
              : () => _run('download', () async {
                    final f = await s.api.downloadDataset(d.id, d.originalFileName);
                    if (!context.mounted) return;
                    await saveBytes(context, f.bytes, f.fileName);
                  }, reload: false),
        ),
        MobileListRow(leading: icon(Icons.upload_file_rounded), title: 'Upload a different file', onTap: () => s.go(AppRoute.upload)),
        MobileListRow(
          leading: icon(Icons.delete_outline_rounded, z.errorFg),
          title: 'Delete dataset',
          onTap: _busy != null
              ? null
              : () async {
                  final ok = await confirm(context, title: 'Delete dataset?', message: '“${d.originalFileName}” will be removed from your workspace, with its dashboards and reports.', confirmLabel: 'Delete', danger: true);
                  if (!ok) return;
                  await _run('delete', () async {
                    await s.api.deleteDataset(d.id);
                    s.forgetDataset(d.id);
                    s.go(AppRoute.datasets);
                  }, success: 'Dataset deleted.', reload: false);
                },
        ),
      ]));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 16), children[i]],
    ]);
  }

  Pill _columnPill(ColumnProfile c, QualityReport? q) {
    final issues = q?.issues.where((i) => i.column == c.name).toList() ?? [];
    if (issues.isEmpty && !c.isConstant) return const Pill('Clean', tone: Tone.success);
    final i = issues.isNotEmpty ? issues.first : null;
    final label = i == null ? 'Constant' : (i.isMissing ? 'Missing' : (i.isMixedTypes ? 'Formats' : i.title.split(' ').first));
    return Pill(label, tone: i?.severity == 'error' ? Tone.error : Tone.warn);
  }

  Widget _mobileIssue(BuildContext context, QualityIssue i) {
    final z = context.z;
    final numeric = _profile?.column(i.column)?.isNumeric ?? false;
    final name = '${i.title}${i.column ?? ''}';
    final busy = _busy == 'plan:$name';
    final color = i.severity == 'error' ? z.errorFg : (i.severity == 'info' ? z.textMuted : z.warnFg);
    final Widget action;
    if (i.isDuplicates) {
      action = ZButton(label: 'Remove duplicates', height: 40, loading: busy, onPressed: _busy != null ? null : () => _propose(name, _opsFor(i)));
    } else if (i.isMissing) {
      action = Wrap(spacing: 8, runSpacing: 8, children: [
        ZButton(label: 'Drop rows', height: 40, style: ZButtonStyle.outline, loading: busy, onPressed: _busy != null ? null : () => _propose(name, _opsFor(i))),
        if (numeric) ZButton(label: 'Fill with median', height: 40, style: ZButtonStyle.secondary, onPressed: _busy != null ? null : () => _propose(name, _opsFor(i, strategy: 'fill_median'))),
      ]);
    } else {
      action = Text('No automatic fix — the cleaning engine supports duplicates and missing values.', style: TextStyle(color: z.textMuted, fontSize: 12.5));
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: z.border))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('▲', style: TextStyle(color: color, fontSize: 11)),
          const SizedBox(width: 8),
          Expanded(child: Text('${i.title}${i.column != null ? ' · ${i.column}' : ''}', style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600))),
        ]),
        const SizedBox(height: 6),
        Text(i.issue, style: TextStyle(color: z.textSecondary, fontSize: 13, height: 1.4)),
        const SizedBox(height: 10),
        action,
      ]),
    );
  }

  Widget _content(BuildContext context, AppState s, Dataset? d) {
    if (s.currentDatasetId == null) return const NoDatasetState();
    if (_loading && _profile == null) return const LoadingBox(label: 'Loading profile…', height: 400);
    if (_error != null) return PageBody(children: [ErrorBanner(_error!, onRetry: _load)]);
    final p = _profile;
    final q = _quality;

    final children = <Widget>[];
    if (d != null && (d.status == 'Failed' || p == null)) {
      children.add(ErrorBanner(
        d.status == 'Failed' ? 'Profiling failed: ${d.errorMessage ?? 'the file couldn’t be read.'} Check the file and reprocess, or upload a different file.' : 'The profile isn’t available yet.',
        tone: d.status == 'Failed' ? Tone.error : Tone.warn,
      ));
    }
    if (p != null) {
      children.add(_stats(context, p, q));
      children.add(LayoutBuilder(builder: (context, c) {
        final table = _columns(context, p, q);
        final aside = _issues(context, q);
        if (c.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [table, const SizedBox(height: 20), aside]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: table), const SizedBox(width: 20), SizedBox(width: 360, child: aside)]);
      }));
    }
    children.add(LayoutBuilder(builder: (context, c) {
      final plans = _plansCard(context);
      final versions = _versionsCard(context);
      final anomalies = _anomaliesCard(context);
      if (c.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [plans, const SizedBox(height: 20), anomalies, const SizedBox(height: 20), versions]);
      return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: plans),
        const SizedBox(width: 20),
        Expanded(child: anomalies),
        const SizedBox(width: 20),
        Expanded(child: versions),
      ]);
    }));
    final metrics = _metrics;
    children.add(ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('Saved metrics'),
        const SizedBox(height: 8),
        if (metrics == null || metrics.isEmpty)
          const Text('Run a dashboard analysis to save metrics.')
        else
          SelectableText(const JsonEncoder.withIndent('  ').convert(metrics)),
      ]),
    ));
    children.add(Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
      ZButton(label: 'Upload a different file', style: ZButtonStyle.secondary, onPressed: () => s.go(AppRoute.upload)),
      ZButton(
        label: 'Re-run profiling',
        style: ZButtonStyle.secondary,
        icon: Icons.refresh_rounded,
        loading: _busy == 'profile',
        onPressed: _busy != null ? null : () => _run('profile', () => s.api.runProfile(d!.id), success: 'Profile refreshed.'),
      ),
      ZButton(
        label: 'Reprocess file',
        style: ZButtonStyle.secondary,
        loading: _busy == 'reprocess',
        onPressed: _busy != null ? null : () => _run('reprocess', () => s.api.reprocess(d!.id), success: 'Reprocessing finished.'),
      ),
      ZButton(
        label: 'Download file',
        style: ZButtonStyle.secondary,
        icon: Icons.download_rounded,
        loading: _busy == 'download',
        onPressed: _busy != null
            ? null
            : () => _run('download', () async {
                  final f = await s.api.downloadDataset(d!.id, d.originalFileName);
                  if (!context.mounted) return;
                  await saveBytes(context, f.bytes, f.fileName);
                }, reload: false),
      ),
      ZButton(
        label: 'Delete dataset',
        style: ZButtonStyle.danger,
        loading: _busy == 'delete',
        onPressed: _busy != null
            ? null
            : () async {
                final ok = await confirm(context, title: 'Delete dataset?', message: '“${d!.originalFileName}” will be removed from your workspace, with its dashboards and reports.', confirmLabel: 'Delete', danger: true);
                if (!ok) return;
                await _run('delete', () async {
                  await s.api.deleteDataset(d.id);
                  s.forgetDataset(d.id);
                  s.go(AppRoute.datasets);
                }, success: 'Dataset deleted.', reload: false);
              },
      ),
      const SizedBox(width: 24),
      if (d != null && s.savedModuleOf(d) != null)
        ZButton(label: 'Open saved workflow', onPressed: p == null ? null : () => s.go(AppRoute.mapping)),
    ]));
    if (_loading) children.insert(0, const LinearProgressIndicator(minHeight: 2));
    return PageBody(children: children);
  }

  Widget _stat(BuildContext context, String label, Widget value, String caption, {Widget? extra}) {
    final z = context.z;
    return ZCard(
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(color: z.textMuted, fontSize: 13)),
        const SizedBox(height: 8),
        value,
        if (extra != null) ...[const SizedBox(height: 8), extra],
        const SizedBox(height: 6),
        Text(caption, style: TextStyle(color: z.textMuted, fontSize: 12.5)),
      ]),
    );
  }

  Widget _stats(BuildContext context, DatasetProfile p, QualityReport? q) {
    final z = context.z;
    final score = q?.score;
    final scoreColor = score == null ? z.textMuted : (score >= 80 ? z.successFg : (score >= 60 ? z.warnFg : z.errorFg));
    final types = p.columns.map((c) => c.type).toSet().length;
    final cards = [
      _stat(context, 'Rows', Text(fmtInt(p.rowCount), style: heading(28, color: z.text)), context.read<AppState>().currentDataset?.fileFormat.toUpperCase() == 'CSV' ? 'CSV file' : 'First sheet'),
      _stat(context, 'Columns', Text(fmtInt(p.columnCount), style: heading(28, color: z.text)), '$types type${types == 1 ? '' : 's'} detected'),
      _stat(context, 'Missing cells', Text(fmtPct(p.missingCellPct), style: heading(28, color: z.text)), '${p.columnsWithMissing} column${p.columnsWithMissing == 1 ? '' : 's'} affected'),
      _stat(context, 'Duplicate rows', Text(fmtInt(p.duplicateRows), style: heading(28, color: z.text)), '${fmtPct(p.rowCount == 0 ? 0 : p.duplicateRows / p.rowCount * 100)} of rows'),
      _stat(
        context,
        'Quality score',
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Text(score?.toString() ?? '—', style: heading(28, color: z.text)),
          Text(' / 100', style: TextStyle(color: z.textMuted, fontSize: 14)),
        ]),
        score == null ? 'Quality report unavailable' : (score >= 80 ? 'Good — ready to analyze' : (score >= 60 ? 'Fair — review the issues' : 'Poor — fix issues first')),
        extra: ProgressLine(value: (score ?? 0) / 100, color: scoreColor),
      ),
    ];
    return LayoutBuilder(builder: (context, c) {
      final cols = c.maxWidth >= 1100 ? 5 : (c.maxWidth >= 700 ? 3 : 2);
      final w = (c.maxWidth - (cols - 1) * 16) / cols;
      return Wrap(spacing: 16, runSpacing: 16, children: [for (final card in cards) SizedBox(width: w, child: card)]);
    });
  }

  String _typeLabel(ColumnProfile c) {
    final dtype = _schema?.dtypes[c.name] ?? _preview?.dtypes[c.name];
    final role = c.semanticRole;
    final base = switch (c.type) {
      'numeric' => (c.min != null && c.max != null && c.min == c.min!.roundToDouble() && c.max == c.max!.roundToDouble()) ? 'Integer' : 'Decimal',
      'datetime' => 'Date',
      'boolean' => 'Boolean',
      _ => c.uniqueCount <= 30 ? 'Category' : 'Text',
    };
    final r = switch (role) { 'identifier' => ' (ID)', 'currency' => ' · Currency', 'datetime' when base != 'Date' => ' · Date-like', 'email' => ' · Email', 'location' => ' · Location', _ => '' };
    return dtype == null || dtype.toLowerCase() == base.toLowerCase() ? '$base$r' : '$base$r · $dtype';
  }

  String _sample(ColumnProfile c) {
    if (c.topCategories.isNotEmpty) return c.topCategories.keys.first;
    if (c.mean != null) return 'avg ${fmtNum(c.mean, decimals: 2)}';
    return '—';
  }

  Widget _columns(BuildContext context, DatasetProfile p, QualityReport? q) {
    final z = context.z;
    Widget quality(ColumnProfile c) {
      final issues = q?.issues.where((i) => i.column == c.name).toList() ?? [];
      if (issues.isEmpty && !c.isConstant) return Pill('Clean', tone: Tone.success, icon: '✓');
      final i = issues.isNotEmpty ? issues.first : null;
      final label = i == null ? 'Constant value' : (i.isMissing ? '${fmtInt(c.missingCount)} missing' : i.title);
      return Pill(label, tone: (i?.severity == 'error') ? Tone.error : Tone.warn, icon: '▲');
    }

    return ZCard(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: SectionHeader('Columns', trailing: Text('Types detected automatically', style: TextStyle(color: z.textMuted, fontSize: 13))),
        ),
        ZTable(
          minWidth: 720,
          columns: const ['Column', 'Detected type', 'Missing', 'Unique', 'Sample', 'Quality'],
          rows: [
            for (final c in p.columns)
              [
                Text(c.name, overflow: TextOverflow.ellipsis, style: cellText(context, strong: true)),
                Text(_typeLabel(c), style: cellText(context)),
                Text(fmtPct(c.missingPercentage), style: cellText(context)),
                Text(fmtInt(c.uniqueCount), style: cellText(context)),
                Text(_sample(c), overflow: TextOverflow.ellipsis, style: cellText(context, color: z.textMuted)),
                quality(c),
              ],
          ],
        ),
      ]),
    );
  }

  Widget _issues(BuildContext context, QualityReport? q) {
    final z = context.z;
    final issues = q?.issues ?? [];
    final fixable = issues.where((i) => i.isDuplicates || i.isMissing).toList();
    final p = _profile;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(q == null ? 'Quality report unavailable' : '${issues.length} issue${issues.length == 1 ? '' : 's'} found', style: heading(18, color: z.text))),
          ZButton(
            label: 'Fix all recommended',
            height: 36,
            loading: _busy == 'plan:Recommended fixes',
            onPressed: fixable.isEmpty || _busy != null
                ? null
                : () => _propose('Recommended fixes', [
                      if (fixable.any((i) => i.isDuplicates)) CleaningOperation(type: 'remove_duplicates'),
                      for (final i in fixable.where((i) => i.isMissing))
                        CleaningOperation(type: 'handle_missing_values', column: i.column, strategy: (p?.column(i.column)?.isNumeric ?? false) ? 'fill_median' : 'drop'),
                    ]),
          ),
        ]),
        const SizedBox(height: 14),
        if (issues.isEmpty) Text(q == null ? 'Run profiling to check data quality.' : 'No issues — your data looks clean.', style: TextStyle(color: z.textMuted)),
        for (final i in issues) _issueCard(context, i),
        const SizedBox(height: 6),
        Text(
          'Checks cover missing values, duplicates, constant columns and mixed types. They cannot confirm that values are factually correct — review samples before analysis.',
          style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.45),
        ),
      ]),
    );
  }

  Widget _issueCard(BuildContext context, QualityIssue i) {
    final z = context.z;
    final numeric = _profile?.column(i.column)?.isNumeric ?? false;
    final key = 'plan:${i.title}${i.column ?? ''}';
    final busy = _busy == key;
    final actions = <Widget>[];
    if (i.isDuplicates) {
      actions.add(ZButton(label: 'Remove duplicates', height: 34, style: ZButtonStyle.outline, loading: busy, onPressed: _busy != null ? null : () => _propose('${i.title}${i.column ?? ''}', _opsFor(i))));
    } else if (i.isMissing) {
      actions.add(ZButton(label: 'Drop rows', height: 34, style: ZButtonStyle.outline, loading: busy, onPressed: _busy != null ? null : () => _propose('${i.title}${i.column ?? ''}', _opsFor(i))));
      if (numeric) {
        actions.add(ZButton(label: 'Fill with median', height: 34, style: ZButtonStyle.secondary, onPressed: _busy != null ? null : () => _propose('${i.title}${i.column ?? ''}', _opsFor(i, strategy: 'fill_median'))));
        actions.add(ZButton(label: 'Fill with mean', height: 34, style: ZButtonStyle.secondary, onPressed: _busy != null ? null : () => _propose('${i.title}${i.column ?? ''}', _opsFor(i, strategy: 'fill_mean'))));
      }
    }
    final color = i.severity == 'error' ? z.errorFg : (i.severity == 'info' ? z.textMuted : z.warnFg);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(12), border: Border.all(color: z.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('▲', style: TextStyle(color: color, fontSize: 12)),
          const SizedBox(width: 8),
          Expanded(child: Text('${i.title}${i.column != null ? ' · ${i.column}' : ''}', style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600))),
          Pill(i.severity, tone: i.severity == 'error' ? Tone.error : (i.severity == 'info' ? Tone.neutral : Tone.warn)),
        ]),
        const SizedBox(height: 6),
        Text(i.issue, style: TextStyle(color: z.textSecondary, fontSize: 13.5, height: 1.45)),
        if (i.recommendation.isNotEmpty) Text(i.recommendation, style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.45)),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: actions),
      ]),
    );
  }

  Widget _plansCard(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('Cleaning plans', subtitle: 'Proposed fixes need your approval', size: 16),
        const SizedBox(height: 12),
        if (_plans.isEmpty) Text('No cleaning plans yet.', style: TextStyle(color: z.textMuted, fontSize: 13)),
        for (final p in _plans.take(6))
          InkWell(
            onTap: () async {
              final s = context.read<AppState>();
              final fresh = await s.api.getCleaningPlan(s.currentDatasetId!, p.id).catchError((_) => p);
              if (mounted) await _reviewPlan(fresh);
            },
            borderRadius: BorderRadius.circular(8),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(p.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
                    Text(
                      '${p.operations.length} operation${p.operations.length == 1 ? '' : 's'}${(p.affectedRowCount ?? p.rowsRemoved) != null ? ' · ${fmtInt(p.affectedRowCount ?? p.rowsRemoved)} rows removed' : ''} · ${fmtRelative(p.createdAt)}',
                      style: TextStyle(color: z.textMuted, fontSize: 12.5),
                    ),
                  ]),
                ),
                if (_busy == 'exec:${p.id}' || _busy == 'reject:${p.id}') const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) else Pill(p.status, tone: _planTone(p.status)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _versionsCard(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('Versions', subtitle: 'Original upload and cleaned copies', size: 16),
        const SizedBox(height: 12),
        if (_versions.isEmpty) Text('No versions recorded.', style: TextStyle(color: z.textMuted, fontSize: 13)),
        for (final v in _versions.take(6))
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _openVersion(context, v),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(children: [
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(8)),
                  child: Text('v${v.versionNumber}', style: TextStyle(color: z.text, fontSize: 12, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(v.changeDescription ?? 'Version ${v.versionNumber}', overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    Text('${v.rowCount != null ? '${fmtInt(v.rowCount)} rows · ' : ''}${fmtBytes(v.fileSizeBytes)} · ${fmtRelative(v.createdAt)}', style: TextStyle(color: z.textMuted, fontSize: 12.5)),
                  ]),
                ),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _anomaliesCard(BuildContext context) {
    final z = context.z;
    final s = context.read<AppState>();
    final a = _anomalies;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader(
          'Outliers',
          subtitle: a == null ? 'Not checked yet' : '${fmtInt(a.total)} unusual values found',
          size: 16,
          trailing: ZButton(
            label: a == null ? 'Detect' : 'Re-check',
            height: 34,
            style: ZButtonStyle.outline,
            loading: _busy == 'anomalies',
            onPressed: _busy != null
                ? null
                : () => _run('anomalies', () async {
                      final r = await s.api.detectAnomalies(s.currentDatasetId!);
                      if (mounted) setState(() => _anomalies = r);
                    }, reload: false),
          ),
        ),
        const SizedBox(height: 12),
        if (a != null && a.items.isEmpty) Text('No outliers in numeric columns.', style: TextStyle(color: z.textMuted, fontSize: 13)),
        for (final i in (a?.items ?? <AnomalyItem>[]).take(6))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(i.column, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                  Text(
                    i.type.replaceAll('_', ' ') +
                        (i.details['lower_bound'] != null ? ' · expected ${fmtNum(i.details['lower_bound'] as num?)} – ${fmtNum(i.details['upper_bound'] as num?)}' : ''),
                    style: TextStyle(color: z.textMuted, fontSize: 12.5),
                  ),
                ]),
              ),
              Pill('${fmtInt(i.count)} rows', tone: Tone.warn),
            ]),
          ),
      ]),
    );
  }
}
