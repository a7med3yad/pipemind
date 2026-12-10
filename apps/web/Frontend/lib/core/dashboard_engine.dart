import 'dart:math' as math;

import '../api/api_client.dart';
import '../models/models.dart';
import 'format.dart';
import 'modules.dart';

class Kpi {
  Kpi(this.label, this.value, {this.suffix = '', this.delta, this.deltaUp, this.caption = '', this.available = true});
  final String label;
  final String value;
  final String suffix;
  final String? delta;
  final bool? deltaUp;
  final String caption;
  final bool available;

  factory Kpi.unavailable(String label, String reason) => Kpi(label, 'Unavailable', caption: reason, available: false);
}

class BarItem {
  BarItem(this.label, this.value, this.display);
  final String label;
  final double value;
  final String display;
}

enum PanelKind { hbars, vbars, donut, table, series }

class Panel {
  Panel({
    required this.title,
    this.subtitle = '',
    required this.kind,
    this.items = const [],
    this.columns = const [],
    this.rows = const [],
    this.note,
    this.unavailable,
  });
  final String title;
  final String subtitle;
  final PanelKind kind;
  final List<BarItem> items;
  final List<String> columns;
  final List<List<String>> rows;
  final String? note;

  /// When set, the panel can't be drawn and shows this reason instead.
  final String? unavailable;
}

class DashboardData {
  DashboardData({
    required this.datasetId,
    required this.kpis,
    required this.trend,
    required this.panels,
    this.metricsError,
    required this.context,
    required this.computedAt,
  });

  final String datasetId;
  final List<Kpi> kpis;
  final Panel trend;
  final List<Panel> panels;
  final String? metricsError;

  /// Plain-text summary of the calculated results, used to ground Copilot prompts.
  final String context;
  final DateTime computedAt;

  List<String> get sharedResults => [
        ...kpis.where((k) => k.available).map((k) => k.label),
        if (trend.unavailable == null) trend.title,
        ...panels.where((p) => p.unavailable == null).map((p) => p.title),
      ];
}

typedef _NumericStats = ({
  double? sum,
  double? mean,
  double? median,
  double? min,
  double? max,
  double? std,
  int? count,
});

/// Builds a dashboard from the analytics engine (`POST /datasets/{id}/metrics`)
/// and the stored `DatasetProfile` for **any** tabular dataset — no hardcoded
/// business domain required.
class DashboardEngine {
  DashboardEngine(this.api, this.dataset, this.mapping, this.currency);

  final ZAnalystApi api;
  final Dataset dataset;
  final Map<String, String> mapping;
  final String currency;

  String? metricsError;
  late DatasetProfile profile;

  static final _additiveNameRe = RegExp(
    r'(amount|revenue|sales|total|cost|spend|profit|qty|quantity|units|leads|clicks|impressions|conversions|count|volume|orders|income|budget)',
    caseSensitive: false,
  );

  String? col(String key) {
    final c = mapping[key];
    return (c == null || c.isEmpty || profile.column(c) == null) ? null : c;
  }

  Future<DashboardData> build() async {
    profile = dataset.profile ?? await api.getProfile(dataset.id);
    return _buildGeneric();
  }

  // ───────── engine calls ─────────

  bool _isNumeric(String? c) => c != null && (profile.column(c)?.isNumeric ?? false);

  bool _isCurrency(String? c) => c != null && (profile.column(c)?.semanticRole ?? '').toLowerCase() == 'currency';

  bool _isAdditive(String c) => _isCurrency(c) || _additiveNameRe.hasMatch(c);

  String _totalLabel(String c) => c.toLowerCase().startsWith('total') ? c : 'Total $c';

  String _fmtVal(String c, double v, {bool compact = true}) {
    if (_isCurrency(c)) return fmtMoney(v, currency, compact: compact);
    return compact ? fmtCompact(v) : fmtNum(v);
  }

  Future<Map<String, _NumericStats>> _stats(List<String?> cols) async {
    final numeric = cols.whereType<String>().where(_isNumeric).toSet().toList();
    if (numeric.isEmpty) return {};
    try {
      final r = await api.calculateMetrics(
        dataset.id,
        metricTypes: ['numeric_summary'],
        valueColumns: numeric,
        persist: false,
      );
      final s = (r['numeric_summary'] as Map?) ?? {};
      final out = <String, _NumericStats>{};
      for (final c in numeric) {
        final m = s[c];
        if (m is Map) {
          out[c] = (
            sum: (m['sum'] as num?)?.toDouble(),
            mean: (m['mean'] as num?)?.toDouble(),
            median: (m['median'] as num?)?.toDouble(),
            min: (m['min'] as num?)?.toDouble(),
            max: (m['max'] as num?)?.toDouble(),
            std: (m['std'] as num?)?.toDouble(),
            count: (m['count'] as num?)?.toInt(),
          );
        }
      }
      return out;
    } on ApiException catch (e) {
      metricsError ??= e.message;
      // Fallback from the stored profile.
      return {
        for (final c in numeric)
          if (profile.column(c) case final cp?)
            c: (
              sum: cp.mean == null ? null : cp.mean! * (profile.rowCount - cp.missingCount),
              mean: cp.mean,
              median: cp.median,
              min: cp.min,
              max: cp.max,
              std: cp.std,
              count: profile.rowCount - cp.missingCount,
            ),
      };
    }
  }

  /// group_aggregation: column -> label -> (sum, mean, count).
  Future<Map<String, Map<String, ({double sum, double mean, int count})>>?> _group(
    String? by,
    List<String?> values, {
    int topN = 10,
  }) async {
    final numeric = values.whereType<String>().where((c) => c != by && _isNumeric(c)).toSet().toList();
    if (by == null || numeric.isEmpty) return null;
    try {
      final r = await api.calculateMetrics(
        dataset.id,
        metricTypes: ['group_aggregation'],
        groupBy: by,
        valueColumns: numeric,
        topN: topN,
        persist: false,
      );
      final g = (r['group_aggregation'] as Map?) ?? {};
      final out = <String, Map<String, ({double sum, double mean, int count})>>{};
      for (final c in numeric) {
        final m = g[c];
        if (m is! Map) continue;
        final labels = (m['labels'] as List? ?? []).map((e) => e.toString()).toList();
        final sums = (m['sum'] as List? ?? []);
        final means = (m['mean'] as List? ?? []);
        final counts = (m['count'] as List? ?? []);
        out[c] = {
          for (var i = 0; i < labels.length; i++)
            if (i < sums.length && i < means.length && sums[i] is num && means[i] is num)
              labels[i]: (
                sum: (sums[i] as num).toDouble(),
                mean: (means[i] as num).toDouble(),
                count: (i < counts.length && counts[i] is num) ? (counts[i] as num).toInt() : 0,
              ),
        };
      }
      return out;
    } on ApiException catch (e) {
      metricsError ??= e.message;
      return null;
    }
  }

  /// Row counts per group value.
  Future<Map<String, double>?> _counts(String? by, {int topN = 5000}) async {
    if (by == null) return null;
    final p = profile.column(by);
    if (p != null && p.topCategories.isNotEmpty && p.uniqueCount <= p.topCategories.length) {
      return p.topCategories.map((k, v) => MapEntry(k, v.toDouble()));
    }
    try {
      final result = await api.calculateMetrics(
        dataset.id,
        metricTypes: ['group_counts'],
        groupBy: by,
        valueColumns: [],
        topN: topN,
        persist: false,
      );
      final group = result['group_counts'];
      if (group is! Map) return null;
      final labels = group['labels'] as List;
      final counts = group['counts'] as List;
      return {
        for (var i = 0; i < labels.length; i++) labels[i].toString(): (counts[i] as num).toDouble(),
      };
    } on ApiException catch (e) {
      metricsError ??= e.message;
      return null;
    }
  }

  Future<Map<String, double>?> _correlations(String target, List<String> numericCols) async {
    if (numericCols.length < 2) return null;
    try {
      final result = await api.calculateMetrics(
        dataset.id,
        metricTypes: ['correlation'],
        valueColumns: numericCols.take(8).toList(),
        persist: false,
      );
      final corr = result['correlation'];
      if (corr is! Map) return null;
      final row = corr[target];
      if (row is! Map) return null;
      final out = <String, double>{};
      row.forEach((k, v) {
        final key = k.toString();
        if (key != target && v is num && !v.isNaN && !v.isInfinite) {
          out[key] = v.toDouble();
        }
      });
      return out;
    } on ApiException {
      return null;
    }
  }

  // ───────── time buckets ─────────

  static DateTime? parseDate(String s) {
    final t = s.trim();
    final d = DateTime.tryParse(t);
    if (d != null) return d;
    final ym = RegExp(r'^(\d{4})[-/](\d{1,2})$').firstMatch(t);
    if (ym != null) return DateTime(int.parse(ym.group(1)!), int.parse(ym.group(2)!));
    final dmy = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{4})').firstMatch(t);
    if (dmy != null) {
      final a = int.parse(dmy.group(1)!), b = int.parse(dmy.group(2)!), y = int.parse(dmy.group(3)!);
      final (day, month) = b > 12 ? (b, a) : (a, b);
      if (month >= 1 && month <= 12) return DateTime(y, month, day.clamp(1, 31));
    }
    return null;
  }

  /// Buckets label->value pairs by calendar month. Returns null if most labels aren't dates.
  static List<({DateTime month, double value})>? byMonth(Map<String, double> values) {
    final buckets = <DateTime, double>{};
    var parsed = 0;
    values.forEach((label, v) {
      final d = parseDate(label);
      if (d == null) return;
      parsed++;
      final k = DateTime(d.year, d.month);
      buckets[k] = (buckets[k] ?? 0) + v;
    });
    if (values.isEmpty || parsed < values.length * 0.8) return null;
    final keys = buckets.keys.toList()..sort();
    return [for (final k in keys) (month: k, value: buckets[k]!)];
  }

  static List<({DateTime week, double value})>? byWeek(Map<String, double> values) {
    final buckets = <DateTime, double>{};
    var parsed = 0;
    values.forEach((label, v) {
      final d = parseDate(label);
      if (d == null) return;
      parsed++;
      final monday = DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));
      buckets[monday] = (buckets[monday] ?? 0) + v;
    });
    if (values.isEmpty || parsed < values.length * 0.8) return null;
    final keys = buckets.keys.toList()..sort();
    return [for (final k in keys) (week: k, value: buckets[k]!)];
  }

  /// Compares the last period with the previous one (quarters when >= 6 months).
  static ({double pct, String label})? periodChange(List<({DateTime month, double value})> s) {
    if (s.length >= 6) {
      final last = s.sublist(s.length - 3).fold<double>(0, (a, e) => a + e.value);
      final prev = s.sublist(s.length - 6, s.length - 3).fold<double>(0, (a, e) => a + e.value);
      if (prev == 0) return null;
      return (pct: (last - prev) / prev * 100, label: 'last 3 months vs previous 3');
    }
    if (s.length >= 2) {
      final last = s.last.value, prev = s[s.length - 2].value;
      if (prev == 0) return null;
      return (pct: (last - prev) / prev * 100, label: '${monthShort(s.last.month.month)} vs ${monthShort(s[s.length - 2].month.month)}');
    }
    return null;
  }

  String _contextFrom(List<Kpi> kpis, List<Panel> panels, Panel trend) {
    final b = StringBuffer('Dashboard results for dataset "${dataset.name}" (${dataset.originalFileName}, ${fmtInt(profile.rowCount)} rows, ${fmtInt(profile.columnCount)} columns).\n');
    for (final k in kpis) {
      b.writeln('- ${k.label}: ${k.available ? '${k.value}${k.suffix}' : 'unavailable'}${k.delta != null ? ' (${k.delta} ${k.caption})' : ''}');
    }
    for (final p in [trend, ...panels]) {
      if (p.unavailable != null) continue;
      if (p.kind == PanelKind.table) {
        b.writeln('${p.title}: ${p.rows.map((r) => r.join(' | ')).join('; ')} (columns: ${p.columns.join(', ')})');
      } else {
        b.writeln('${p.title} (${p.subtitle}): ${p.items.map((i) => '${i.label}=${i.display}').join(', ')}');
      }
    }
    return b.toString();
  }

  // ───────── Generic dataset builder ─────────

  Future<DashboardData> _buildGeneric() async {
    final dateCol = col('dateColumn');
    final primary = col('primaryMetric');
    final secondary = col('secondaryMetric');
    final groupCol = col('groupBy');
    final secondaryGroup = col('secondaryGroup');

    // Collect up to 4 non-identifier numeric columns (putting user-selected primary/secondary first).
    final allNumeric = <String>[
      if (primary != null) primary,
      if (secondary != null && secondary != primary) secondary,
      for (final c in profile.columns)
        if (c.isNumeric && !c.isConstant && !isLikelyIdentifier(c) && c.name != primary && c.name != secondary) c.name,
    ];
    if (allNumeric.isEmpty) {
      for (final c in profile.columns) {
        if (c.isNumeric && !c.isConstant && c.name != primary && c.name != secondary) {
          allNumeric.add(c.name);
        }
      }
    }

    final trackedNumeric = allNumeric.take(4).toList();
    final stats = await _stats(trackedNumeric);

    // Time-series aggregation if a date column is mapped/detected.
    List<({DateTime month, double value})>? monthly;
    List<({DateTime week, double value})>? weekly;
    if (dateCol != null) {
      if (primary != null) {
        final g = await _group(dateCol, [primary], topN: 100000);
        final m = g?[primary];
        if (m != null) {
          final seriesMap = m.map((k, v) => MapEntry(k, _isAdditive(primary) ? v.sum : v.mean));
          monthly = byMonth(seriesMap);
          if (monthly == null) weekly = byWeek(seriesMap);
        }
      } else {
        final c = await _counts(dateCol, topN: 100000);
        if (c != null) {
          monthly = byMonth(c);
          if (monthly == null) weekly = byWeek(c);
        }
      }
    }
    final change = monthly == null ? null : periodChange(monthly);

    // ── KPIs ──
    final completeness = (100 - profile.missingCellPct).clamp(0, 100);
    final kpis = <Kpi>[
      Kpi(
        'Total Rows',
        fmtInt(profile.rowCount),
        caption: '${fmtInt(profile.columnCount)} columns · ${fmtInt(profile.duplicateRows)} duplicates',
      ),
      Kpi(
        'Data Completeness',
        completeness.toStringAsFixed(1),
        suffix: '%',
        caption: profile.totalMissing == 0
            ? 'No missing values'
            : '${fmtInt(profile.totalMissing)} missing across ${profile.columnsWithMissing} cols',
      ),
    ];

    if (primary != null && stats[primary] != null) {
      final st = stats[primary]!;
      final additive = _isAdditive(primary);
      if (additive && st.sum != null) {
        kpis.add(Kpi(
          _totalLabel(primary),
          _fmtVal(primary, st.sum!),
          delta: change == null ? null : '${change.pct >= 0 ? '▲' : '▼'} ${fmtSigned(change.pct)}',
          deltaUp: change == null ? null : change.pct >= 0,
          caption: change?.label ?? 'Sum across ${fmtInt(st.count ?? profile.rowCount)} rows',
        ));
      }
      if (st.mean != null) {
        final rangeText = (st.min != null && st.max != null)
            ? 'Min ${fmtNum(st.min)} · Max ${fmtNum(st.max)}'
            : (st.median != null ? 'Median ${fmtNum(st.median)}' : 'Average');
        kpis.add(Kpi(
          'Avg $primary',
          _fmtVal(primary, st.mean!, compact: _isCurrency(primary)),
          caption: rangeText,
        ));
      }
      if (!additive && st.min != null && st.max != null) {
        kpis.add(Kpi(
          '$primary Range',
          '${fmtNum(st.min)} – ${fmtNum(st.max)}',
          caption: st.median != null ? 'Median ${fmtNum(st.median)}' : 'Min to max',
        ));
      }
    }

    if (change != null) {
      kpis.add(Kpi(
        'Period Growth',
        change.pct.toStringAsFixed(1),
        suffix: '%',
        deltaUp: change.pct >= 0,
        caption: change.label,
      ));
    }

    for (final extra in trackedNumeric.where((c) => c != primary).take(2)) {
      final st = stats[extra];
      if (st == null) continue;
      if (_isAdditive(extra) && st.sum != null) {
        kpis.add(Kpi(
          _totalLabel(extra),
          _fmtVal(extra, st.sum!),
          caption: st.mean != null ? 'Avg ${_fmtVal(extra, st.mean!, compact: false)}' : 'Sum of $extra',
        ));
      } else if (st.mean != null) {
        kpis.add(Kpi(
          'Avg $extra',
          _fmtVal(extra, st.mean!, compact: _isCurrency(extra)),
          caption: (st.min != null && st.max != null) ? 'Range ${fmtNum(st.min)} – ${fmtNum(st.max)}' : 'Mean of $extra',
        ));
      }
    }

    // If no numeric columns were available, surface categorical highlights in KPIs.
    if (trackedNumeric.isEmpty && groupCol != null) {
      final gp = profile.column(groupCol);
      if (gp != null) {
        kpis.add(Kpi('Unique $groupCol', fmtInt(gp.uniqueCount), caption: 'Distinct categories'));
        if (gp.topCategories.isNotEmpty) {
          final top = gp.topCategories.entries.first;
          kpis.add(Kpi('Top $groupCol', top.key, caption: '${fmtInt(top.value)} records'));
        }
      }
    }

    // ── Group queries (reused across trend, bars, and summary table) ──
    final groupMetrics = [
      if (primary != null) primary,
      if (secondary != null && secondary != primary) secondary,
    ];
    final groupCounts = await _counts(groupCol);
    final groupAgg = (groupCol != null && groupMetrics.isNotEmpty)
        ? await _group(groupCol, groupMetrics, topN: 12)
        : null;

    // ── Primary trend / overview chart ──
    late final Panel trend;
    var usedGroupPrimaryInTrend = false;
    if (monthly != null && monthly.isNotEmpty) {
      final slice = monthly.length > 12 ? monthly.sublist(monthly.length - 12) : monthly;
      final metricTitle = primary ?? 'Records';
      trend = Panel(
        title: primary != null ? '$metricTitle over time' : 'Records over time',
        subtitle: '${_isCurrency(primary) ? '$currency · ' : ''}${monthShort(monthly.first.month.month)} ${monthly.first.month.year} – ${monthShort(monthly.last.month.month)} ${monthly.last.month.year}',
        kind: PanelKind.series,
        items: [
          for (final p in slice)
            BarItem(
              monthShort(p.month.month),
              p.value,
              primary != null ? fmtCompact(p.value) : fmtInt(p.value),
            ),
        ],
      );
    } else if (weekly != null && weekly.isNotEmpty) {
      final slice = weekly.length > 12 ? weekly.sublist(weekly.length - 12) : weekly;
      trend = Panel(
        title: primary != null ? '$primary by week' : 'Records by week',
        subtitle: 'Latest ${slice.length} weeks',
        kind: PanelKind.series,
        items: [
          for (var i = 0; i < slice.length; i++)
            BarItem('W${i + 1}', slice[i].value, primary != null ? fmtCompact(slice[i].value) : fmtInt(slice[i].value)),
        ],
      );
    } else if (groupCol != null && primary != null && groupAgg?[primary] != null && groupAgg![primary]!.isNotEmpty) {
      usedGroupPrimaryInTrend = true;
      final additive = _isAdditive(primary);
      final entries = groupAgg[primary]!.entries.take(8).toList();
      trend = Panel(
        title: '${additive ? 'Total' : 'Average'} $primary by $groupCol',
        subtitle: _isCurrency(primary) ? currency : (additive ? 'Sum' : 'Mean'),
        kind: PanelKind.vbars,
        items: [
          for (final e in entries)
            BarItem(
              _abbr(e.key),
              additive ? e.value.sum : e.value.mean,
              additive ? fmtCompact(e.value.sum) : fmtNum(e.value.mean),
            ),
        ],
      );
    } else if (groupCol != null && groupCounts != null && groupCounts.isNotEmpty) {
      usedGroupPrimaryInTrend = true;
      final sorted = groupCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      trend = Panel(
        title: 'Records by $groupCol',
        subtitle: 'Row count',
        kind: PanelKind.vbars,
        items: [for (final e in sorted.take(8)) BarItem(_abbr(e.key), e.value, fmtInt(e.value))],
      );
    } else if (trackedNumeric.length >= 2) {
      trend = Panel(
        title: 'Numeric column averages',
        subtitle: 'Mean value per column',
        kind: PanelKind.vbars,
        items: [
          for (final c in trackedNumeric)
            if (stats[c]?.mean != null) BarItem(_abbr(c), stats[c]!.mean!.abs(), fmtNum(stats[c]!.mean)),
        ],
      );
    } else {
      trend = Panel(
        title: 'Trend overview',
        kind: PanelKind.series,
        unavailable: dateCol == null
            ? 'Map a Date / Time column or a Group by column in Column mapping to visualize trends.'
            : 'The “$dateCol” values couldn’t be parsed as dates.',
      );
    }

    // ── Panel 1: Category breakdown (horizontal bars) ──
    late final Panel breakdownPanel;
    if (groupCol != null && !usedGroupPrimaryInTrend && primary != null && groupAgg?[primary] != null) {
      final additive = _isAdditive(primary);
      final entries = groupAgg![primary]!.entries.take(8).toList();
      final missing = profile.column(groupCol)?.missingCount ?? 0;
      breakdownPanel = Panel(
        title: '${additive ? '' : 'Average '}$primary by $groupCol'.trim(),
        subtitle: _isCurrency(primary) ? currency : (additive ? 'Sum' : 'Mean'),
        kind: PanelKind.hbars,
        items: [
          for (final e in entries)
            BarItem(
              e.key,
              additive ? e.value.sum : e.value.mean,
              additive ? fmtCompact(e.value.sum) : fmtNum(e.value.mean),
            ),
        ],
        note: missing > 0 ? '${fmtInt(missing)} rows without $groupCol are excluded.' : null,
      );
    } else if (groupCol != null && usedGroupPrimaryInTrend && secondary != null && groupAgg?[secondary] != null) {
      final additive = _isAdditive(secondary);
      final entries = groupAgg![secondary]!.entries.take(8).toList();
      breakdownPanel = Panel(
        title: '${additive ? '' : 'Average '}$secondary by $groupCol'.trim(),
        subtitle: _isCurrency(secondary) ? currency : (additive ? 'Sum' : 'Mean'),
        kind: PanelKind.hbars,
        items: [
          for (final e in entries)
            BarItem(
              e.key,
              additive ? e.value.sum : e.value.mean,
              additive ? fmtCompact(e.value.sum) : fmtNum(e.value.mean),
            ),
        ],
      );
    } else if (groupCol != null && groupCounts != null && groupCounts.isNotEmpty) {
      final sorted = groupCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
      breakdownPanel = Panel(
        title: 'Records by $groupCol',
        subtitle: 'Row count',
        kind: PanelKind.hbars,
        items: [for (final e in sorted.take(8)) BarItem(e.key, e.value, fmtInt(e.value))],
      );
    } else if (trackedNumeric.isNotEmpty) {
      breakdownPanel = Panel(
        title: 'Numeric column summary',
        subtitle: 'Mean values',
        kind: PanelKind.hbars,
        items: [
          for (final c in trackedNumeric)
            if (stats[c]?.mean != null) BarItem(c, stats[c]!.mean!.abs(), fmtNum(stats[c]!.mean)),
        ],
      );
    } else {
      breakdownPanel = Panel(
        title: 'Category breakdown',
        kind: PanelKind.hbars,
        unavailable: 'Map a “Group by (category)” column to compare groups.',
      );
    }

    // ── Panel 2: Distribution share (donut) or Correlations (hbars) ──
    late final Panel secondPanel;
    final donutCol = secondaryGroup ?? groupCol;
    if (secondaryGroup != null) {
      final secCounts = await _counts(secondaryGroup);
      if (secCounts != null && secCounts.isNotEmpty) {
        secondPanel = Panel(
          title: '$secondaryGroup share',
          subtitle: 'Share of records',
          kind: PanelKind.donut,
          items: _shares(secCounts, profile.column(secondaryGroup)?.uniqueCount),
        );
      } else {
        secondPanel = Panel(title: '$secondaryGroup share', kind: PanelKind.donut, unavailable: 'No category counts available.');
      }
    } else if (primary != null && allNumeric.length >= 2) {
      final corrs = await _correlations(primary, allNumeric);
      if (corrs != null && corrs.isNotEmpty) {
        final sorted = corrs.entries.toList()..sort((a, b) => b.value.abs().compareTo(a.value.abs()));
        secondPanel = Panel(
          title: 'Correlations with $primary',
          subtitle: 'Pearson r',
          kind: PanelKind.hbars,
          items: [
            for (final e in sorted.take(6)) BarItem(e.key, e.value.abs(), fmtSigned(e.value, suffix: '', decimals: 2)),
          ],
        );
      } else if (donutCol != null && groupCounts != null && groupCounts.isNotEmpty) {
        secondPanel = Panel(
          title: '$donutCol share',
          subtitle: 'Share of records',
          kind: PanelKind.donut,
          items: _shares(groupCounts, profile.column(donutCol)?.uniqueCount),
        );
      } else {
        secondPanel = Panel(
          title: 'Distribution',
          kind: PanelKind.donut,
          unavailable: 'Add a categorical column or 2+ numeric columns to view distributions.',
        );
      }
    } else if (donutCol != null && groupCounts != null && groupCounts.isNotEmpty) {
      secondPanel = Panel(
        title: '$donutCol share',
        subtitle: 'Share of records',
        kind: PanelKind.donut,
        items: _shares(groupCounts, profile.column(donutCol)?.uniqueCount),
      );
    } else {
      secondPanel = Panel(
        title: 'Distribution',
        kind: PanelKind.donut,
        unavailable: 'Map a category column to view distribution share.',
      );
    }

    // ── Panel 3: Summary table ──
    late final Panel tablePanel;
    if (groupCol != null) {
      final names = (groupCounts?.keys.toList() ?? groupAgg?.values.firstOrNull?.keys.toList() ?? [])
        ..sort((a, b) => (groupCounts?[b] ?? 0).compareTo(groupCounts?[a] ?? 0));
      final cols = <String>[
        groupCol,
        'Count',
        if (primary != null && groupAgg?[primary] != null) '${_isAdditive(primary) ? 'Total' : 'Avg'} $primary',
        if (secondary != null && groupAgg?[secondary] != null) '${_isAdditive(secondary) ? 'Total' : 'Avg'} $secondary',
      ];
      tablePanel = Panel(
        title: 'Breakdown by $groupCol',
        kind: PanelKind.table,
        columns: cols,
        rows: [
          for (final n in names.take(6))
            [
              n,
              fmtInt(groupCounts?[n]),
              if (primary != null && groupAgg?[primary] != null)
                groupAgg![primary]![n] == null
                    ? '—'
                    : _fmtVal(primary, _isAdditive(primary) ? groupAgg[primary]![n]!.sum : groupAgg[primary]![n]!.mean, compact: _isAdditive(primary)),
              if (secondary != null && groupAgg?[secondary] != null)
                groupAgg![secondary]![n] == null
                    ? '—'
                    : _fmtVal(secondary, _isAdditive(secondary) ? groupAgg[secondary]![n]!.sum : groupAgg[secondary]![n]!.mean, compact: _isAdditive(secondary)),
            ],
        ],
      );
    } else if (trackedNumeric.isNotEmpty) {
      tablePanel = Panel(
        title: 'Numeric columns summary',
        kind: PanelKind.table,
        columns: ['Column', 'Mean', 'Median', 'Min', 'Max'],
        rows: [
          for (final c in trackedNumeric)
            if (stats[c] case final st?)
              [c, fmtNum(st.mean), fmtNum(st.median), fmtNum(st.min), fmtNum(st.max)],
        ],
      );
    } else {
      tablePanel = Panel(
        title: 'Columns overview',
        kind: PanelKind.table,
        columns: ['Column', 'Type', 'Unique', 'Missing'],
        rows: [
          for (final c in profile.columns.take(8))
            [c.name, c.type, fmtInt(c.uniqueCount), fmtInt(c.missingCount)],
        ],
      );
    }

    final panels = [breakdownPanel, secondPanel, tablePanel];
    return DashboardData(
      datasetId: dataset.id,
      kpis: kpis,
      trend: trend,
      panels: panels,
      metricsError: metricsError,
      context: _contextFrom(kpis, panels, trend),
      computedAt: DateTime.now(),
    );
  }

  List<BarItem> _shares(Map<String, double> values, int? uniqueCount) {
    final total = values.values.fold<double>(0, (a, b) => a + b);
    if (total <= 0) return [];
    final sorted = values.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final head = sorted.take(4).toList();
    final rest = sorted.skip(4).fold<double>(0, (a, e) => a + e.value);
    final restCount = math.max(sorted.length - 4, (uniqueCount ?? sorted.length) - 4);
    return [
      for (final e in head) BarItem(e.key, e.value / total * 100, fmtPct(e.value / total * 100, decimals: 0)),
      if (rest > 0) BarItem('Other ($restCount)', rest / total * 100, fmtPct(rest / total * 100, decimals: 0)),
    ];
  }

  String _abbr(String s) => s.length <= 8 ? s : '${s.substring(0, 7)}.';
}
