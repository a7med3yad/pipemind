import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/dashboard_engine.dart';
import '../core/format.dart';
import '../core/modules.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';
import 'copilot_screen.dart' show cleanAiText;
import 'forecast_dialog.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  Dataset? _dataset;
  DashboardData? _data;
  bool _loading = true;
  String? _error;
  bool _usingSuggested = false;
  bool _insightsLoading = false;
  String? _insightsError;
  String? _loadedDatasetId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final activeId = context.watch<AppState>().currentDatasetId;
    if (!_loading && activeId != null && activeId != _loadedDatasetId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  Future<void> _load({bool force = false}) async {
    final s = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (s.datasets.isEmpty) await s.refreshDatasets();
      Dataset? d = s.currentDataset;
      if (d == null) {
        final ready = s.datasets.where((x) => x.status == 'Ready' || x.status == 'Analyzed').toList();
        final pick = ready.isNotEmpty ? ready.first : (s.datasets.isNotEmpty ? s.datasets.first : null);
        if (pick != null) d = await s.openDataset(pick.id);
      } else if (d.profile == null) {
        d = await s.openDataset(d.id);
      }
      _dataset = d;
      _loadedDatasetId = d?.id;
      if (d == null) return;

      var mapping = s.mappingFor(d.id);
      _usingSuggested = mapping == null;
      if (mapping == null) {
        final profile = d.profile ?? await s.api.getProfile(d.id);
        mapping = defaultMappingFromProfile(profile);
      }

      if (!force && s.dashboards[d.id] != null) {
        _data = s.dashboards[d.id];
      } else {
        _data = await DashboardEngine(s.api, d, mapping, s.currency).build();
        s.dashboards[d.id] = _data!;
      }
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _generateInsights() async {
    final s = context.read<AppState>();
    final d = _dataset, data = _data;
    if (d == null || data == null) return;
    setState(() {
      _insightsLoading = true;
      _insightsError = null;
    });
    try {
      final answer = await s.api.analyze(
        d.id,
        'Show up to three useful numerical facts from the stored dataset evidence, '
        'such as totals, averages, group counts, or missing-value counts.',
      );
      s.dashboardInsights[d.id] = cleanAiText(answer);
    } on ApiException catch (e) {
      _insightsError = e.message;
    } finally {
      if (mounted) setState(() => _insightsLoading = false);
    }
  }

  Future<void> _export() async {
    final data = _data, d = _dataset;
    if (data == null || d == null) return;
    final b = StringBuffer('Section,Item,Value,Note\n');
    String q(String v) => '"${v.replaceAll('"', '""')}"';
    for (final k in data.kpis) {
      b.writeln([q('KPI'), q(k.label), q(k.available ? '${k.value}${k.suffix}' : 'Unavailable'), q(k.caption)].join(','));
    }
    for (final p in [data.trend, ...data.panels]) {
      if (p.unavailable != null) continue;
      if (p.kind == PanelKind.table) {
        for (final r in p.rows) {
          b.writeln([q(p.title), q(r.first), q(r.skip(1).join(' | ')), q(p.columns.skip(1).join(' | '))].join(','));
        }
      } else {
        for (final i in p.items) {
          b.writeln([q(p.title), q(i.label), q(i.display), q(p.subtitle)].join(','));
        }
      }
    }
    await saveBytes(context, Uint8List.fromList(utf8.encode(b.toString())), '${d.name}_dashboard.csv', extensions: ['csv']);
  }

  Future<void> _downloadTable(Panel p) async {
    String q(String v) => '"${v.replaceAll('"', '""')}"';
    final csv = [p.columns.map(q).join(','), for (final r in p.rows) r.map(q).join(',')].join('\n');
    await saveBytes(context, Uint8List.fromList(utf8.encode(csv)), '${p.title.toLowerCase().replaceAll(' ', '_')}.csv', extensions: ['csv']);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return AppShell(
      breadcrumb: _dataset == null ? 'Dashboard' : 'Dashboard / ${_dataset!.originalFileName}',
      title: 'Dashboard',
      actions: [
        if (_dataset != null)
          ZButton(
            label: 'Configure columns',
            style: ZButtonStyle.outline,
            icon: Icons.compare_arrows_rounded,
            height: 40,
            onPressed: () => s.go(AppRoute.mapping),
          ),
      ],
      mobile: MobileChrome(
        title: 'Dashboard',
        subtitle: _dataset?.originalFileName ?? 'Any dataset',
        actions: [
          MobileIconButton(icon: Icons.refresh_rounded, label: 'Recalculate', onPressed: _loading ? null : () => _load(force: true)),
          MobileIconButton(icon: Icons.ios_share_rounded, label: 'Export CSV', onPressed: _data == null ? null : _export),
        ],
        body: _mobileBody(context, s),
        tabBar: true,
      ),
      child: _body(context, s),
    );
  }

  // ───────── Phone layout ─────────

  void _pickDataset(BuildContext context, AppState s) {
    final list = s.datasets;
    showMobileSheet(
      context,
      title: 'Datasets',
      builder: (ctx) => Column(children: [
        if (list.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('No datasets yet.', style: TextStyle(color: ctx.z.textMuted))),
        for (final d in list)
          MobileListRow(
            dot: d.id == _dataset?.id ? ctx.z.brand : ctx.z.textFaint,
            title: d.originalFileName,
            subtitle: '${s.sessionStatus(d).label} · ${fmtRelative(d.lastActivity)}',
            trailing: d.id == _dataset?.id ? Icon(Icons.check_rounded, color: ctx.z.successFg) : null,
            onTap: () async {
              Navigator.pop(ctx);
              try {
                await s.openDataset(d.id);
                await _load();
              } catch (e) {
                if (context.mounted) toast(context, e.toString(), error: true);
              }
            },
          ),
      ]),
    );
  }

  Widget _mobileBody(BuildContext context, AppState s) {
    final z = context.z;
    if (_loading && _data == null) return const LoadingBox(label: 'Calculating KPIs…', height: 320);
    if (_dataset == null) {
      return EmptyState(
        icon: Icons.dashboard_outlined,
        title: 'No dataset yet',
        message: 'Upload any CSV or Excel file to build this dashboard.',
        action: ZButton(label: 'Upload dataset →', onPressed: () => s.go(AppRoute.upload)),
      );
    }
    if (_error != null && _data == null) return ErrorBanner(_error!, onRetry: () => _load(force: true));
    final data = _data!;
    final insights = s.dashboardInsights[_dataset!.id];
    final insightLines = insights == null
        ? <String>[]
        : insights.split('\n').map((l) => l.trim().replaceFirst(RegExp(r'^([-*•]|\d+[.)])\s*'), '')).where((l) => l.isNotEmpty).toList();

    final children = <Widget>[
      SizedBox(
        height: 36,
        child: ListView(scrollDirection: Axis.horizontal, clipBehavior: Clip.none, children: [
          MobileChip(icon: Icons.table_chart_outlined, label: 'Whole dataset', selected: true, onTap: () => _pickDataset(context, s)),
          const SizedBox(width: 8),
          MobileChip(icon: Icons.swap_horiz_rounded, label: 'Change dataset', onTap: () => _pickDataset(context, s)),
          const SizedBox(width: 8),
          MobileChip(icon: Icons.compare_arrows_rounded, label: 'Mapping', onTap: () => s.go(AppRoute.mapping)),
          const SizedBox(width: 8),
          MobileChip(icon: Icons.description_outlined, label: 'Create report', onTap: () => s.go(AppRoute.reports)),
        ]),
      ),
      if (_loading) const LinearProgressIndicator(minHeight: 2),
      if (_usingSuggested) ErrorBanner('Using auto-detected column roles. Tap “Mapping” to customize.', tone: Tone.neutral, onRetry: null),
      if (data.metricsError != null) ErrorBanner('Some results came from the stored profile: ${data.metricsError}', tone: Tone.warn),
      MobileGrid(children: [
        for (final k in data.kpis)
          MobileKpiTile(
            label: k.label,
            value: k.available ? '${k.value}${k.suffix}' : 'Unavailable',
            delta: k.available ? k.delta : null,
            deltaUp: k.deltaUp,
            caption: k.caption,
          ),
      ]),
      _panelCard(context, data.trend),
      RedChrome(
        child: Builder(builder: (context) {
          final hz = context.z;
          return MobileCard(
            color: hz.hero,
            borderColor: hz.onRed ? null : hz.heroSoft,
            padding: const EdgeInsets.all(16),
            onTap: () => s.go(AppRoute.copilot),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(color: hz.heroIconBg, borderRadius: BorderRadius.circular(8)),
                child: Icon(Icons.auto_awesome, size: 16, color: hz.heroIconFg),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('COPILOT INSIGHT', style: TextStyle(color: hz.onRed ? hz.heroTextMuted : hz.link, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
                  const SizedBox(height: 6),
                  if (_insightsLoading)
                    const Padding(padding: EdgeInsets.symmetric(vertical: 8), child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)))
                  else if (insightLines.isEmpty) ...[
                    Text(
                      _insightsError ?? 'Get a plain-language summary of these KPIs.',
                      style: TextStyle(color: _insightsError != null ? hz.errorFg : hz.heroText, fontSize: 14, height: 1.45),
                    ),
                    const SizedBox(height: 10),
                    ZButton(label: 'Generate insights', height: 38, onPressed: _generateInsights),
                  ] else ...[
                    for (final l in insightLines.take(3)) Padding(padding: const EdgeInsets.only(bottom: 10), child: _insightLine(l)),
                    Text('Ask a follow-up →', style: TextStyle(color: hz.heroText, fontSize: 13, fontWeight: FontWeight.w700)),
                  ],
                ]),
              ),
            ]),
          );
        }),
      ),
      for (final p in data.panels)
        if (p.kind == PanelKind.table && p.unavailable == null)
          MobileListCard(
            title: p.title,
            action: 'CSV',
            onAction: () => _downloadTable(p),
            rows: [
              for (final r in p.rows)
                MobileListRow(
                  title: r.first,
                  subtitle: r.length > 2 ? [for (var i = 1; i < r.length - 1; i++) '${r[i]} ${p.columns[i].toLowerCase()}'].join(' · ') : null,
                  trailing: Text(r.length > 1 ? r.last : '', style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
                ),
              if (p.note != null) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 14), child: Text(p.note!, style: TextStyle(color: z.textMuted, fontSize: 12.5))),
            ],
          )
        else
          _panelCard(context, p),
      Text('Calculated ${fmtRelative(data.computedAt)} by the PipeMind analytics engine.', style: TextStyle(color: z.textFaint, fontSize: 12)),
    ];
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 14), children[i]],
    ]);
  }

  Widget _body(BuildContext context, AppState s) {
    final z = context.z;
    if (_loading && _data == null) return const LoadingBox(label: 'Calculating KPIs with the analytics engine…', height: 420);
    if (_dataset == null) {
      return EmptyState(
        icon: Icons.dashboard_outlined,
        title: 'No dataset yet',
        message: 'Upload any CSV or Excel file to build this dashboard.',
        action: ZButton(label: 'Upload dataset →', onPressed: () => s.go(AppRoute.upload)),
      );
    }
    if (_error != null && _data == null) return PageBody(children: [ErrorBanner(_error!, onRetry: () => _load(force: true))]);
    final data = _data!;
    final insights = s.dashboardInsights[_dataset!.id];

    return PageBody(gap: 20, children: [
      // Filter bar
      Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
        const Padding(padding: EdgeInsets.only(bottom: 10), child: DatasetPicker()),
        ZButton(label: 'Recalculate', style: ZButtonStyle.secondary, icon: Icons.refresh_rounded, height: 40, loading: _loading, onPressed: () => _load(force: true)),
        ZButton(label: 'Export', style: ZButtonStyle.secondary, icon: Icons.download_rounded, height: 40, onPressed: _export),
        ZButton(
          label: 'Forecast',
          style: ZButtonStyle.secondary,
          height: 40,
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => ForecastDialog(api: s.api, datasetId: _dataset!.id),
          ),
        ),
        ZButton(label: 'Create report', height: 40, onPressed: () => s.go(AppRoute.reports)),
      ]),
      if (_usingSuggested)
        Row(children: [
          const Expanded(child: ErrorBanner('Using auto-detected column roles. You can customize which columns are charted anytime.', tone: Tone.neutral)),
          const SizedBox(width: 12),
          ZButton(label: 'Customize columns', style: ZButtonStyle.outline, height: 40, onPressed: () => s.go(AppRoute.mapping)),
        ]),
      if (data.metricsError != null)
        ErrorBanner('Some results came from the stored profile because the metrics service returned an error: ${data.metricsError}', tone: Tone.warn),
      _kpiRow(context, data),
      LayoutBuilder(builder: (context, c) {
        final trend = _panelCard(context, data.trend);
        final wide = c.maxWidth >= 1000;
        final aside = RedChrome(child: Builder(builder: (context) => _insightsCard(context, s, insights, fill: wide)));
        if (!wide) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [trend, const SizedBox(height: 20), aside]);
        return IntrinsicHeight(
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Expanded(flex: 2, child: trend), const SizedBox(width: 20), Expanded(child: aside)]),
        );
      }),
      LayoutBuilder(builder: (context, c) {
        final cards = [for (final p in data.panels) _panelCard(context, p)];
        if (c.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final w in cards) Padding(padding: const EdgeInsets.only(bottom: 20), child: w)]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < cards.length; i++) ...[if (i > 0) const SizedBox(width: 20), Expanded(child: cards[i])],
        ]);
      }),
      Text('Calculated ${fmtRelative(data.computedAt)} by the PipeMind analytics engine.', style: TextStyle(color: z.textFaint, fontSize: 12)),
    ]);
  }

  Widget _kpiRow(BuildContext context, DashboardData data) {
    final z = context.z;
    return LayoutBuilder(builder: (context, c) {
      final n = data.kpis.length;
      final cols = c.maxWidth >= 1200 ? n.clamp(1, 6) : (c.maxWidth >= 800 ? 3 : 2);
      final w = (c.maxWidth - (cols - 1) * 16) / cols;
      return Wrap(spacing: 16, runSpacing: 16, children: [
        for (final k in data.kpis)
          SizedBox(
            width: w,
            child: ZCard(
              padding: const EdgeInsets.all(18),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(k.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 13)),
                const SizedBox(height: 8),
                if (k.available)
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                      Text(k.value, style: heading(26, color: z.text)),
                      if (k.suffix.isNotEmpty) Text(k.suffix, style: heading(18, color: z.textMuted)),
                    ]),
                  )
                else
                  Text('Unavailable', style: heading(20, color: z.textFaint)),
                const SizedBox(height: 8),
                Row(children: [
                  if (k.delta != null) ...[
                    Text(k.delta!, style: TextStyle(color: (k.deltaUp ?? true) ? z.successFg : z.errorFg, fontSize: 12.5, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 6),
                  ],
                  Expanded(child: Text(k.caption, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 12.5))),
                ]),
              ]),
            ),
          ),
      ]);
    });
  }

  Widget _panelCard(BuildContext context, Panel p) {
    final z = context.z;
    final chartColor = z.link;
    Widget body;
    if (p.unavailable != null) {
      body = Container(
        height: p.kind == PanelKind.series ? 240 : 160,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.all(20),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.insights_outlined, color: z.textFaint),
          const SizedBox(height: 8),
          Text('Unavailable', style: TextStyle(color: z.text, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(p.unavailable!, textAlign: TextAlign.center, style: TextStyle(color: z.textMuted, fontSize: 13, height: 1.4)),
        ]),
      );
    } else if (p.items.isEmpty && p.rows.isEmpty) {
      body = SizedBox(height: 120, child: Center(child: Text('No data to show.', style: TextStyle(color: z.textMuted))));
    } else {
      body = switch (p.kind) {
        PanelKind.series => SeriesChart(items: p.items, color: chartColor),
        PanelKind.hbars => HBarList(items: p.items, color: chartColor),
        PanelKind.vbars => VBarChart(items: p.items, color: chartColor),
        PanelKind.donut => DonutChart(items: p.items, centerTop: '${p.items.length}', centerBottom: 'groups'),
        PanelKind.table => ZTable(
            columns: p.columns,
            numericColumns: {for (var i = 1; i < p.columns.length; i++) i},
            rows: [for (final r in p.rows) [for (var i = 0; i < r.length; i++) Text(r[i], overflow: TextOverflow.ellipsis, style: cellText(context, strong: i == 0))]],
          ),
      };
    }
    final isTable = p.kind == PanelKind.table && p.unavailable == null;
    return ZCard(
      padding: isTable ? EdgeInsets.zero : const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: isTable ? const EdgeInsets.fromLTRB(20, 18, 20, 14) : const EdgeInsets.only(bottom: 16),
          child: SectionHeader(
            p.title,
            size: 16,
            subtitle: !isTable && isMobileLayout(context) && p.subtitle.isNotEmpty ? p.subtitle : null,
            trailing: isTable
                ? ZButton(label: 'Download CSV', style: ZButtonStyle.secondary, height: 34, onPressed: () => _downloadTable(p))
                : (p.subtitle.isNotEmpty && !isMobileLayout(context)
                    ? Flexible(child: Text(p.subtitle, textAlign: TextAlign.right, style: TextStyle(color: z.textMuted, fontSize: 12.5)))
                    : null),
          ),
        ),
        body,
        if (p.note != null) Padding(padding: EdgeInsets.fromLTRB(isTable ? 20 : 0, 12, isTable ? 20 : 0, isTable ? 16 : 0), child: Text(p.note!, style: TextStyle(color: z.textMuted, fontSize: 12.5))),
      ]),
    );
  }

  Widget _insightsCard(BuildContext context, AppState s, String? insights, {bool fill = false}) {
    final z = context.z;
    final lines = insights == null
        ? <String>[]
        : insights.split('\n').map((l) => l.trim().replaceFirst(RegExp(r'^([-*•]|\d+[.)])\s*'), '')).where((l) => l.isNotEmpty).take(5).toList();
    return ZCard(
      color: z.hero,
      padding: const EdgeInsets.all(20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(width: 30, height: 30, decoration: BoxDecoration(color: z.heroIconBg, borderRadius: BorderRadius.circular(8)), child: Icon(Icons.auto_awesome, size: 16, color: z.heroIconFg)),
          const SizedBox(width: 10),
          Expanded(child: Text('Copilot insights', style: heading(17, color: z.heroText))),
          Text('Grounded in KPIs', style: TextStyle(color: z.heroTextMuted, fontSize: 12)),
        ]),
        const SizedBox(height: 14),
        if (_insightsLoading)
          const Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)))
        else if (lines.isEmpty) ...[
          Text(
            _insightsError ?? 'Generate plain-language insights from the KPIs on this dashboard. Only calculated results are shared with the Copilot.',
            style: TextStyle(color: _insightsError != null ? z.errorFg : z.heroTextMuted, fontSize: 13.5, height: 1.5),
          ),
          const SizedBox(height: 14),
          ZButton(label: 'Generate insights', icon: Icons.auto_awesome_outlined, onPressed: _generateInsights),
        ] else ...[
          for (final l in lines)
            Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: z.heroSoft, borderRadius: BorderRadius.circular(10)),
              child: _insightLine(l),
            ),
          Align(alignment: Alignment.centerLeft, child: ZLink('Regenerate', onTap: _generateInsights)),
        ],
        if (fill) const Spacer(),
        const SizedBox(height: 12),
        Material(
          color: z.heroField,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10), side: BorderSide(color: z.heroBorder, width: 1.5)),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => s.go(AppRoute.copilot),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.centerLeft,
              child: Text('Ask about this dashboard…', style: TextStyle(color: z.heroText, fontSize: 14)),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _insightLine(String line) {
    final tags = RegExp(r'\[([^\]]+)\]').allMatches(line).map((mm) => mm.group(1)!).toList();
    final text = line.replaceAll(RegExp(r'\s*\[[^\]]+\]'), '').trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(text, style: TextStyle(color: context.z.heroText, fontSize: 13.5, height: 1.45)),
      if (tags.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [for (final t in tags) SourceTag(t)]),
      ],
    ]);
  }
}
