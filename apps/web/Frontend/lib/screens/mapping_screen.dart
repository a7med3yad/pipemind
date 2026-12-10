import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/modules.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/charts.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';

/// Column → analytical field mapping. The API has no mapping endpoint, so
/// mappings are suggested and stored on this device, then used to choose
/// which columns the metrics engine aggregates.
class MappingScreen extends StatefulWidget {
  const MappingScreen({super.key});

  @override
  State<MappingScreen> createState() => _MappingScreenState();
}

class _MappingScreenState extends State<MappingScreen> {
  bool _loading = true;
  String? _error;
  List<String> _columns = [];
  DatasetProfile? _profile;
  Map<String, FieldMatch> _suggested = {};
  final Map<String, String?> _mapping = {};
  final Set<String> _confirmed = {};
  AnalyticsModule? _module;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = context.read<AppState>();
    final id = s.currentDatasetId;
    if (id == null) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = s.currentDataset?.id == id ? s.currentDataset! : await s.openDataset(id);
      _profile = d.profile ?? await s.api.getProfile(id);
      DatasetSchema? schema;
      try {
        schema = await s.api.schema(id);
      } on ApiException {
        schema = null;
      }
      _columns = (schema?.columns.isNotEmpty ?? false) ? schema!.columns : _profile!.columns.map((c) => c.name).toList();
      _module = s.moduleOf(d);
      _suggested = suggestMapping(_module!, _columns, types: {for (final c in _profile!.columns) c.name: c.type});
      final saved = s.mappingFor(id);
      _mapping.clear();
      _confirmed.clear();
      for (final f in _module!.fields) {
        if (saved != null) {
          final v = saved[f.key];
          _mapping[f.key] = (v != null && v.isNotEmpty && _columns.contains(v)) ? v : null;
          _confirmed.add(f.key);
        } else {
          _mapping[f.key] = _suggested[f.key]?.column;
        }
      }
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _reset() {
    setState(() {
      _confirmed.clear();
      for (final f in _module!.fields) {
        _mapping[f.key] = _suggested[f.key]?.column;
      }
    });
  }

  bool _needsReview(String key) => !_confirmed.contains(key) && _suggested[key]?.quality == MatchQuality.partial && _mapping[key] == _suggested[key]?.column && _mapping[key] != null;

  String _hint(ModuleField f) {
    final col = _mapping[f.key];
    if (col == null) return f.required ? 'Required — choose a column' : 'Not in this dataset? Leave unmapped.';
    final p = _profile?.column(col);
    final m = _suggested[f.key];
    final info = <String>[];
    if (!_confirmed.contains(f.key) && m?.column == col) {
      info.add(switch (m!.quality) {
        MatchQuality.exact => 'Exact match',
        MatchQuality.synonym => 'Matched synonym of “${m.synonym}”',
        MatchQuality.partial => 'Suggested — please confirm',
        MatchQuality.none => '',
      });
    }
    if (p != null) {
      if (p.isNumeric) {
        info.add('Numeric');
      } else if (p.uniqueCount <= 50) {
        info.add('${fmtInt(p.uniqueCount)} distinct values');
      } else {
        info.add('Text · ${fmtInt(p.uniqueCount)} unique');
      }
      if (p.missingCount > 0) info.add('${fmtInt(p.missingCount)} missing');
    }
    if (f.kind == FieldKind.numeric && p != null && !p.isNumeric) info.add('⚠ not numeric');
    return info.where((e) => e.isNotEmpty).join(' · ');
  }

  void _save() {
    final s = context.read<AppState>();
    final m = {for (final e in _mapping.entries) if (e.value != null) e.key: e.value!};
    s.saveMapping(s.currentDatasetId!, m);
    s.go(AppRoute.dashboard, module: _module);
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final d = s.currentDataset;
    return AppShell(
      breadcrumb: d == null ? 'Column mapping' : '${s.moduleOf(d).title} / ${d.originalFileName}',
      title: 'Map columns to analytical fields',
      below: const WorkflowStepper(current: 4),
      mobile: MobileChrome(
        title: 'Map columns',
        subtitle: _module == null ? null : '${_module!.fields.where((f) => _suggested[f.key]?.column != null).length} of ${_module!.fields.length} matched automatically',
        leading: MobileLeading.back,
        onLeading: () => s.go(AppRoute.profile),
        step: 3,
        stepLabel: 'Map columns',
        body: _mobileBody(context, s),
        bottomBar: MobileButton(
          label: 'Calculate KPIs',
          onPressed: (_module != null && !_loading && _module!.fields.every((f) => !f.required || _mapping[f.key] != null)) ? _save : null,
        ),
      ),
      child: _body(context, s),
    );
  }

  // ───────── Phone layout (design: MobileMapping) ─────────

  ({bool ok, String basis}) _kpiStatus(KpiSpec k) {
    final m = _module!;
    String label(String key) => m.fields.firstWhere((f) => f.key == key).label;
    final missing = k.fields.where((f) => _mapping[f] == null).toList();
    final review = k.fields.where(_needsReview).toList();
    if (missing.isNotEmpty) return (ok: false, basis: 'Map ${missing.map(label).join(' + ')}');
    if (review.isNotEmpty) return (ok: false, basis: 'Confirm the ${review.map(label).join(' + ')} field');
    return (ok: true, basis: k.basis);
  }

  Widget _mobileBody(BuildContext context, AppState s) {
    if (s.currentDatasetId == null) return const NoDatasetState();
    if (_loading) return const LoadingBox(label: 'Reading columns…', height: 300);
    if (_error != null) return ErrorBanner(_error!, onRetry: _load);
    final z = context.z;
    final m = _module!;
    final ready = m.kpis.where((k) => _kpiStatus(k).ok).length;
    final pending = m.kpis.where((k) => !_kpiStatus(k).ok).toList();

    Pill status(ModuleField f) {
      final col = _mapping[f.key];
      if (col == null) return Pill(f.required ? 'Required' : 'Unmapped', tone: f.required ? Tone.error : Tone.neutral);
      if (_needsReview(f.key)) return const Pill('Review', tone: Tone.warn);
      if (_confirmed.contains(f.key) || _suggested[f.key]?.column != col) return const Pill('Set', tone: Tone.success);
      return const Pill('Auto', tone: Tone.success);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MobileCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('KPIs ready', style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600))),
            Text('$ready / ${m.kpis.length}', style: heading(16, color: z.text)),
          ]),
          const SizedBox(height: 10),
          ProgressLine(value: ready / m.kpis.length, color: z.successFg),
          if (pending.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text('${pending.first.name}: ${_kpiStatus(pending.first).basis.toLowerCase()}.', style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.4)),
          ],
        ]),
      ),
      const SizedBox(height: 16),
      MobileListCard(
        title: '${m.label} fields',
        action: 'Reset',
        onAction: _reset,
        rows: [
          for (final f in m.fields)
            MobileListRow(
              title: f.required ? '${f.label} *' : f.label,
              subtitle: _mapping[f.key] == null ? 'Not mapped' : '← ${_mapping[f.key]}${_needsReview(f.key) ? ' (suggested)' : ''}',
              trailing: status(f),
              chevron: true,
              onTap: () => _pickColumn(context, f),
            ),
        ],
      ),
      const SizedBox(height: 12),
      Text('* Required. KPIs are calculated by the analytics engine — never by AI.', style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.45)),
    ]);
  }

  /// Bottom sheet with one radio per column (design: "Choose a column for Customer").
  Future<void> _pickColumn(BuildContext context, ModuleField f) async {
    final z = context.z;
    final suggested = _suggested[f.key]?.column;
    var choice = _mapping[f.key] ?? '';
    final result = await showMobileSheet<String>(
      context,
      title: f.label,
      subtitle: 'Which column holds the ${f.label.toLowerCase()}?',
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          RadioGroup<String>(
            groupValue: choice,
            onChanged: (v) => set(() => choice = v ?? ''),
            child: Column(children: [
              for (final c in ['', ..._columns])
                RadioListTile<String>(
                  value: c,
                  contentPadding: EdgeInsets.zero,
                  activeColor: z.brand,
                  title: Text(c.isEmpty ? '— Leave unmapped —' : c, style: TextStyle(color: z.text, fontSize: 15, fontWeight: c.isEmpty ? FontWeight.w400 : FontWeight.w600)),
                  subtitle: c.isNotEmpty && c == suggested
                      ? Text(
                          'SUGGESTED${(_profile?.column(c)?.missingPercentage ?? 0) > 0 ? ' · ${fmtPct(_profile!.column(c)!.missingPercentage)} empty' : ''}',
                          style: TextStyle(color: z.warnFg, fontSize: 11, fontWeight: FontWeight.w700),
                        )
                      : null,
                ),
            ]),
          ),
        ]),
      ),
      footer: (ctx) => MobileButton(label: 'Confirm', onPressed: () => Navigator.pop(ctx, choice)),
    );
    if (result == null || !mounted) return;
    setState(() {
      _mapping[f.key] = result.isEmpty ? null : result;
      _confirmed.add(f.key);
    });
  }

  Widget _body(BuildContext context, AppState s) {
    if (s.currentDatasetId == null) return const NoDatasetState();
    if (_loading) return const LoadingBox(label: 'Reading columns…', height: 400);
    if (_error != null) return PageBody(children: [ErrorBanner(_error!, onRetry: _load)]);
    final m = _module!;
    return PageBody(children: [
      LayoutBuilder(builder: (context, c) {
        final fields = _fieldsCard(context, m);
        final aside = _aside(context, m);
        if (c.maxWidth < 1000) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [fields, const SizedBox(height: 20), aside]);
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: fields), const SizedBox(width: 24), SizedBox(width: 380, child: aside)]);
      }),
    ]);
  }

  Widget _fieldsCard(BuildContext context, AnalyticsModule m) {
    final z = context.z;
    final auto = m.fields.where((f) => _suggested[f.key]?.column != null).length;
    return ZCard(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
          child: SectionHeader(
            '${m.label} fields',
            subtitle: 'PipeMind matched $auto of ${m.fields.length} fields automatically. Review and confirm.',
            trailing: ZButton(label: 'Reset suggestions', style: ZButtonStyle.secondary, height: 36, onPressed: _reset),
          ),
        ),
        Container(
          color: z.surface2,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
          child: Row(children: [
            Expanded(flex: 5, child: Text('PipeMind field', style: TextStyle(color: z.textMuted, fontSize: 12, fontWeight: FontWeight.w600))),
            const SizedBox(width: 36),
            Expanded(flex: 4, child: Text('Your column', style: TextStyle(color: z.textMuted, fontSize: 12, fontWeight: FontWeight.w600))),
            SizedBox(width: 130, child: Text('Status', style: TextStyle(color: z.textMuted, fontSize: 12, fontWeight: FontWeight.w600))),
          ]),
        ),
        for (final f in m.fields) _fieldRow(context, f),
      ]),
    );
  }

  Widget _fieldRow(BuildContext context, ModuleField f) {
    final z = context.z;
    final col = _mapping[f.key];
    final review = _needsReview(f.key);
    final Pill status;
    if (col == null) {
      status = Pill(f.required ? 'Required' : 'Not mapped', tone: f.required ? Tone.error : Tone.neutral);
    } else if (review) {
      status = const Pill('Needs review', tone: Tone.warn, icon: '▲');
    } else if (_confirmed.contains(f.key) || _suggested[f.key]?.column != col) {
      status = const Pill('Confirmed', tone: Tone.success, icon: '✓');
    } else {
      status = const Pill('Auto-mapped', tone: Tone.success, icon: '✓');
    }
    return Container(
      decoration: BoxDecoration(border: Border(top: BorderSide(color: z.sidebarBorder))),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(children: [
        Expanded(
          flex: 5,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(f.label, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600))),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: f.required ? z.brandSoft : z.chip, borderRadius: BorderRadius.circular(4)),
                child: Text(f.required ? 'REQUIRED' : 'OPTIONAL', style: TextStyle(color: f.required ? z.link : z.textMuted, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.5)),
              ),
            ]),
            const SizedBox(height: 3),
            Text(_hint(f), style: TextStyle(color: z.textMuted, fontSize: 12.5)),
          ]),
        ),
        SizedBox(width: 36, child: Center(child: Text('←', style: TextStyle(color: z.textFaint, fontSize: 16)))),
        Expanded(
          flex: 4,
          child: Semantics(
            label: 'Column for ${f.label}',
            child: ZSelect<String>(
              value: col ?? '',
              width: double.infinity,
              items: ['', ..._columns],
              itemLabel: (c) => c.isEmpty ? '— Not mapped —' : c,
              onChanged: (v) => setState(() {
                _mapping[f.key] = v.isEmpty ? null : v;
                _confirmed.add(f.key);
              }),
            ),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(width: 118, child: Align(alignment: Alignment.centerLeft, child: status)),
      ]),
    );
  }

  Widget _aside(BuildContext context, AnalyticsModule m) {
    final z = context.z;
    final reviews = m.fields.where((f) => _needsReview(f.key)).toList();
    final missingRequired = m.fields.where((f) => f.required && _mapping[f.key] == null).toList();
    ({bool ok, String basis}) avail(KpiSpec k) {
      final missing = k.fields.where((f) => _mapping[f] == null).toList();
      final pendingReview = k.fields.where(_needsReview).toList();
      String label(String key) => m.fields.firstWhere((f) => f.key == key).label;
      if (missing.isNotEmpty) return (ok: false, basis: 'Map ${missing.map(label).join(' + ')}');
      if (pendingReview.isNotEmpty) return (ok: false, basis: 'Confirm the ${pendingReview.map(label).join(' + ')} field');
      return (ok: true, basis: k.basis);
    }

    final ready = m.kpis.where((k) => avail(k).ok).length;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ZCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SectionHeader('KPI availability', size: 16, trailing: Text('$ready of ${m.kpis.length} ready', style: TextStyle(color: z.textMuted, fontSize: 13))),
          const SizedBox(height: 12),
          ProgressLine(value: ready / m.kpis.length, color: z.successFg),
          const SizedBox(height: 12),
          for (final k in m.kpis)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                Icon(avail(k).ok ? Icons.check_circle_rounded : Icons.radio_button_unchecked, size: 18, color: avail(k).ok ? z.successFg : z.textFaint),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(k.name, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    Text(avail(k).basis, style: TextStyle(color: z.textMuted, fontSize: 12)),
                  ]),
                ),
                Text(avail(k).ok ? 'Available' : 'Pending', style: TextStyle(color: avail(k).ok ? z.successFg : z.warnFg, fontSize: 12, fontWeight: FontWeight.w600)),
              ]),
            ),
        ]),
      ),
      for (final f in reviews) ...[
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(14)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('▲ One field needs your confirmation', style: TextStyle(color: z.warnFg, fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              '“${_mapping[f.key]}” looks like the ${f.label} field${(_profile?.column(_mapping[f.key])?.missingPercentage ?? 0) > 0 ? ', but ${fmtPct(_profile!.column(_mapping[f.key])!.missingPercentage)} of rows are empty' : ''}. Confirm to use it, or leave it unmapped.',
              style: TextStyle(color: z.text, fontSize: 13.5, height: 1.45),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 8, children: [
              ZButton(label: 'Confirm', height: 36, onPressed: () => setState(() => _confirmed.add(f.key))),
              ZButton(
                label: 'Leave unmapped',
                height: 36,
                style: ZButtonStyle.secondary,
                onPressed: () => setState(() {
                  _mapping[f.key] = null;
                  _confirmed.add(f.key);
                }),
              ),
            ]),
          ]),
        ),
      ],
      const SizedBox(height: 16),
      ZButton(
        label: 'Calculate KPIs & build dashboard',
        height: 48,
        expand: true,
        onPressed: missingRequired.isEmpty ? _save : null,
        tooltip: missingRequired.isEmpty ? null : 'Map ${missingRequired.map((f) => f.label).join(', ')} first.',
      ),
      const SizedBox(height: 10),
      Text('KPIs are calculated by the analytics engine with documented formulas — never by AI.', textAlign: TextAlign.center, style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.45)),
    ]);
  }
}
