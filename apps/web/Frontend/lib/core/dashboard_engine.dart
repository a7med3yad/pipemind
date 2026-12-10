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
  DashboardData({required this.module, required this.kpis, required this.trend, required this.panels, this.metricsError, required this.context, required this.computedAt});
  final AnalyticsModule module;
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

/// Builds dashboard KPIs from the analytics engine
/// (POST /datasets/{id}/metrics: numeric_summary + group_aggregation) and
/// the stored profile. No AI is involved in any figure.
class DashboardEngine {
  DashboardEngine(this.api, this.dataset, this.module, this.mapping, this.currency);

  final ZAnalystApi api;
  final Dataset dataset;
  final AnalyticsModule module;
  final Map<String, String> mapping;
  final String currency;

  String? metricsError;
  late DatasetProfile profile;

  String? col(String key) {
    final c = mapping[key];
    return (c == null || c.isEmpty) ? null : c;
  }

  Future<DashboardData> build() async {
    profile = dataset.profile ?? await api.getProfile(dataset.id);
    switch (module) {
      case AnalyticsModule.sales:
        return _sales();
      case AnalyticsModule.hr:
        return _hr();
      case AnalyticsModule.marketing:
        return _marketing();
    }
  }

  // ───────── engine calls ─────────

  bool _isNumeric(String? c) => c != null && (profile.column(c)?.isNumeric ?? false);

  Future<Map<String, double>> _sums(List<String?> cols) async {
    final numeric = cols.whereType<String>().where(_isNumeric).toSet().toList();
    if (numeric.isEmpty) return {};
    try {
      final r = await api.calculateMetrics(dataset.id, metricTypes: ['numeric_summary'], valueColumns: numeric, persist: false);
      final s = (r['numeric_summary'] as Map?) ?? {};
      return {
        for (final c in numeric)
          if (s[c] is Map && (s[c] as Map)['sum'] != null) c: ((s[c] as Map)['sum'] as num).toDouble(),
      };
    } on ApiException catch (e) {
      metricsError ??= e.message;
      // Fallback from the profile: sum = mean × non-missing rows.
      return {
        for (final c in numeric)
          if (profile.column(c)?.mean != null) c: profile.column(c)!.mean! * (profile.rowCount - profile.column(c)!.missingCount),
      };
    }
  }

  /// group_aggregation: label → (sum, mean) per value column.
  Future<Map<String, Map<String, ({double sum, double mean})>>?> _group(String? by, List<String?> values, {int topN = 10}) async {
    final numeric = values.whereType<String>().where(_isNumeric).toSet().toList();
    if (by == null || numeric.isEmpty) return null;
    try {
      final r = await api.calculateMetrics(dataset.id, metricTypes: ['group_aggregation'], groupBy: by, valueColumns: numeric, topN: topN, persist: false);
      final g = (r['group_aggregation'] as Map?) ?? {};
      final out = <String, Map<String, ({double sum, double mean})>>{};
      for (final c in numeric) {
        final m = g[c];
        if (m is! Map) continue;
        final labels = (m['labels'] as List? ?? []).map((e) => e.toString()).toList();
        final sums = (m['sum'] as List? ?? []);
        final means = (m['mean'] as List? ?? []);
        out[c] = {
          for (var i = 0; i < labels.length; i++)
            if (i < sums.length && i < means.length && sums[i] is num && means[i] is num)
              labels[i]: (
                sum: (sums[i] as num).toDouble(),
                mean: (means[i] as num).toDouble(),
              ),
        };
      }
      return out;
    } on ApiException catch (e) {
      metricsError ??= e.message;
      return null;
    }
  }

  /// Row counts per group value, including rows with missing numeric measures.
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
        for (var i = 0; i < labels.length; i++)
          labels[i].toString(): (counts[i] as num).toDouble(),
      };
    } on ApiException catch (e) {
      metricsError ??= e.message;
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

  /// Buckets label→value pairs by calendar month. Returns null if most labels aren't dates.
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

  /// Compares the last period with the previous one (quarters when ≥ 6 months).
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

  String _missingFields(List<String> keys) {
    final labels = module.fields.where((f) => keys.contains(f.key)).map((f) => f.label);
    return 'Map ${labels.map((l) => '“$l”').join(' and ')} to calculate.';
  }

  String _money(double v) => fmtMoney(v, currency);

  String _contextFrom(List<Kpi> kpis, List<Panel> panels, Panel trend) {
    final b = StringBuffer('${module.title} results for dataset "${dataset.name}" (${dataset.originalFileName}, ${fmtInt(profile.rowCount)} rows).\n');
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

  // ───────── Sales ─────────

  Future<DashboardData> _sales() async {
    final amount = col('amount'), orderId = col('orderId'), date = col('orderDate');
    final product = col('product'), qty = col('quantity'), category = col('category'), region = col('region');

    final sums = await _sums([amount, qty]);
    final revenue = amount == null ? null : sums[amount];
    final orders = orderId == null ? null : profile.column(orderId)?.uniqueCount;

    // Monthly revenue from group_aggregation by order date.
    List<({DateTime month, double value})>? monthly;
    if (date != null && amount != null) {
      final g = await _group(date, [amount], topN: 100000);
      final m = g?[amount];
      if (m != null) monthly = byMonth(m.map((k, v) => MapEntry(k, v.sum)));
    }
    final change = monthly == null ? null : periodChange(monthly);

    final kpis = <Kpi>[
      revenue == null
          ? Kpi.unavailable('Total Revenue', _missingFields(['amount']))
          : Kpi('Total Revenue', _money(revenue), delta: change == null ? null : '${change.pct >= 0 ? '▲' : '▼'} ${fmtSigned(change.pct)}', deltaUp: change == null ? null : change.pct >= 0, caption: change?.label ?? 'Sum of ${amount!}'),
      orders == null ? Kpi.unavailable('Total Orders', _missingFields(['orderId'])) : Kpi('Total Orders', fmtInt(orders), caption: 'Unique ${orderId!} values'),
      (revenue == null || orders == null || orders == 0)
          ? Kpi.unavailable('Average Order Value', _missingFields(['amount', 'orderId']))
          : Kpi('Average Order Value', _money(revenue / orders), caption: 'Revenue ÷ Orders'),
      change == null
          ? Kpi.unavailable('Sales Growth Rate', date == null ? _missingFields(['orderDate']) : 'Needs at least two months of dated sales.')
          : Kpi('Sales Growth Rate', change.pct.toStringAsFixed(1), suffix: '%', deltaUp: change.pct >= 0, caption: change.label),
    ];

    // Products
    Map<String, ({double sum, double mean})>? prodQty, prodRev;
    if (product != null) {
      final g = await _group(product, [qty, amount], topN: 10);
      prodQty = qty == null ? null : g?[qty];
      prodRev = amount == null ? null : g?[amount];
    }
    if (prodQty != null && prodQty.isNotEmpty) {
      final top = prodQty.entries.first;
      final share = (revenue != null && revenue > 0 && prodRev != null) ? _lookup(prodRev, top.key)?.sum : null;
      kpis.add(Kpi('Best-selling product', top.key, caption: '${fmtInt(top.value.sum)} units${share != null ? ' · ${fmtPct(share / revenue! * 100)} of revenue' : ''}'));
    } else if (prodRev != null && prodRev.isNotEmpty) {
      kpis.add(Kpi('Best-selling product', prodRev.keys.first, caption: '${_money(prodRev.values.first.sum)} revenue'));
    } else if (product != null && profile.column(product)?.topCategories.isNotEmpty == true) {
      final t = profile.column(product)!.topCategories.entries.first;
      kpis.add(Kpi('Best-selling product', t.key, caption: '${fmtInt(t.value)} order lines'));
    } else {
      kpis.add(Kpi.unavailable('Best-selling product', _missingFields(['product'])));
    }

    final trend = monthly == null
        ? Panel(title: 'Monthly revenue', kind: PanelKind.series, unavailable: date == null ? _missingFields(['orderDate']) : 'The order date values couldn’t be read as dates.')
        : Panel(
            title: 'Monthly revenue',
            subtitle: '$currency · ${monthShort(monthly.first.month.month)} ${monthly.first.month.year} – ${monthShort(monthly.last.month.month)} ${monthly.last.month.year}',
            kind: PanelKind.series,
            items: [for (final p in monthly.length > 12 ? monthly.sublist(monthly.length - 12) : monthly) BarItem(monthShort(p.month.month), p.value, fmtCompact(p.value))],
          );

    // Region
    Panel regionPanel;
    if (region == null) {
      regionPanel = Panel(title: 'Revenue by region', kind: PanelKind.hbars, unavailable: _missingFields(['region']));
    } else {
      final g = amount == null ? null : (await _group(region, [amount]))?[amount];
      final missing = profile.column(region)?.missingCount ?? 0;
      if (g != null) {
        regionPanel = Panel(
          title: 'Revenue by region',
          subtitle: currency,
          kind: PanelKind.hbars,
          items: [for (final e in g.entries.take(8)) BarItem(e.key, e.value.sum, fmtCompact(e.value.sum))],
          note: missing > 0 ? '${fmtInt(missing)} rows without a region are excluded from this chart.' : null,
        );
      } else {
        final counts = profile.column(region)?.topCategories ?? {};
        regionPanel = Panel(
          title: 'Orders by region',
          subtitle: 'Order lines (grouped revenue unavailable)',
          kind: PanelKind.hbars,
          items: [for (final e in counts.entries.take(8)) BarItem(e.key, e.value.toDouble(), fmtInt(e.value))],
          note: missing > 0 ? '${fmtInt(missing)} rows without a region are excluded.' : null,
        );
      }
    }

    // Category
    Panel categoryPanel;
    if (category == null) {
      categoryPanel = Panel(title: 'Revenue by category', kind: PanelKind.donut, unavailable: _missingFields(['category']));
    } else {
      final g = amount == null ? null : (await _group(category, [amount], topN: 50))?[amount];
      final values = g != null ? g.map((k, v) => MapEntry(k, v.sum)) : (profile.column(category)?.topCategories ?? {}).map((k, v) => MapEntry(k, v.toDouble()));
      categoryPanel = Panel(
        title: 'Revenue by category',
        subtitle: g != null ? 'Share of total revenue' : 'Share of order lines',
        kind: PanelKind.donut,
        items: _shares(values, profile.column(category)?.uniqueCount),
      );
    }

    // Top products table
    Panel productTable;
    if (product == null) {
      productTable = Panel(title: 'Top products', kind: PanelKind.table, unavailable: _missingFields(['product']));
    } else if (prodRev != null || prodQty != null) {
      final order = (prodRev ?? prodQty)!.keys.take(5).toList();
      productTable = Panel(
        title: 'Top products',
        kind: PanelKind.table,
        columns: ['Product', 'Units', 'Revenue'],
        rows: [
          for (final p in order)
            [p, prodQty == null ? '—' : fmtInt(_lookup(prodQty, p)?.sum), prodRev == null ? '—' : _money(_lookup(prodRev, p)?.sum ?? 0)],
        ],
      );
    } else {
      final counts = profile.column(product)?.topCategories ?? {};
      productTable = Panel(
        title: 'Top products',
        kind: PanelKind.table,
        columns: ['Product', 'Order lines'],
        rows: [for (final e in counts.entries.take(5)) [e.key, fmtInt(e.value)]],
      );
    }

    final panels = [regionPanel, categoryPanel, productTable];
    return DashboardData(module: module, kpis: kpis, trend: trend, panels: panels, metricsError: metricsError, context: _contextFrom(kpis, panels, trend), computedAt: DateTime.now());
  }

  ({double sum, double mean})? _lookup(Map<String, ({double sum, double mean})> m, String k) => m[k];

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

  // ───────── HR ─────────

  static final _leftWords = RegExp(r'(left|leaver|terminat|resign|exit|inactive|former|quit|separated|attrition|^yes$|^true$|^1$)', caseSensitive: false);

  Future<DashboardData> _hr() async {
    final empId = col('employeeId'), dept = col('department'), status = col('status'), hire = col('hireDate');
    final absence = col('absenceDays'), scheduled = col('scheduledDays'), perf = col('performance');

    final total = empId != null ? (profile.column(empId)?.uniqueCount ?? profile.rowCount) : profile.rowCount;

    // Turnover from the status column.
    double? turnover;
    final statusProfile = profile.column(status);
    if (statusProfile != null) {
      if (statusProfile.isNumeric && statusProfile.mean != null && (statusProfile.max ?? 0) <= 1) {
        turnover = statusProfile.mean! * 100;
      } else if (statusProfile.topCategories.isNotEmpty) {
        final leavers = statusProfile.topCategories.entries.where((e) => _leftWords.hasMatch(e.key.trim())).fold<int>(0, (a, e) => a + e.value);
        final all = statusProfile.topCategories.values.fold<int>(0, (a, b) => a + b);
        if (all > 0) turnover = leavers / all * 100;
      }
    }

    final sums = await _sums([absence, scheduled]);
    final abs = absence == null ? null : sums[absence];
    final sch = scheduled == null ? null : sums[scheduled];
    final absRate = (abs != null && sch != null && sch > 0) ? abs / sch * 100 : null;

    // Hires per month.
    List<({DateTime month, double value})>? hires;
    if (hire != null) {
      final c = await _counts(hire);
      if (c != null) hires = byMonth(c);
    }
    double? recruitment;
    if (hires != null && hires.isNotEmpty && total > 0) {
      final cutoff = DateTime(hires.last.month.year - 1, hires.last.month.month + 1);
      final recent = hires.where((h) => !h.month.isBefore(cutoff)).fold<double>(0, (a, h) => a + h.value);
      recruitment = recent / total * 100;
    }

    final kpis = <Kpi>[
      Kpi('Total Employees', fmtInt(total), caption: empId != null ? 'Unique $empId' : 'Rows in dataset'),
      turnover == null ? Kpi.unavailable('Turnover Rate', _missingFields(['status'])) : Kpi('Turnover Rate', turnover.toStringAsFixed(1), suffix: '%', caption: 'Leavers ÷ employees'),
      absRate == null ? Kpi.unavailable('Absenteeism Rate', _missingFields(['absenceDays', 'scheduledDays'])) : Kpi('Absenteeism Rate', absRate.toStringAsFixed(1), suffix: '%', caption: 'Absence ÷ scheduled days'),
      absRate == null ? Kpi.unavailable('Attendance Rate', _missingFields(['absenceDays', 'scheduledDays'])) : Kpi('Attendance Rate', (100 - absRate).toStringAsFixed(1), suffix: '%', caption: '1 − absenteeism'),
      turnover == null ? Kpi.unavailable('Retention Rate', _missingFields(['status'])) : Kpi('Retention Rate', (100 - turnover).toStringAsFixed(1), suffix: '%', caption: '1 − turnover'),
      recruitment == null
          ? Kpi.unavailable('Recruitment Rate', _missingFields(['hireDate']))
          : Kpi('Recruitment Rate', recruitment.toStringAsFixed(1), suffix: '%', caption: '${fmtInt(hires!.where((h) => !h.month.isBefore(DateTime(hires!.last.month.year - 1, hires.last.month.month + 1))).fold<double>(0, (a, h) => a + h.value))} hires in last 12 months'),
    ];

    final trend = hires == null
        ? Panel(title: 'Hires by month', kind: PanelKind.series, unavailable: hire == null ? _missingFields(['hireDate']) : 'Hire dates couldn’t be grouped by month.')
        : Panel(
            title: 'Hires by month',
            subtitle: 'New employees per month',
            kind: PanelKind.series,
            items: [for (final p in hires.length > 12 ? hires.sublist(hires.length - 12) : hires) BarItem(monthShort(p.month.month), p.value, fmtInt(p.value))],
          );

    // Headcount by department.
    final deptCounts = await _counts(dept);
    final headcountPanel = deptCounts == null
        ? Panel(title: 'Headcount by department', kind: PanelKind.hbars, unavailable: _missingFields(['department']))
        : Panel(
            title: 'Headcount by department',
            subtitle: 'Employees',
            kind: PanelKind.hbars,
            items: [for (final e in (deptCounts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(8)) BarItem(e.key, e.value, fmtInt(e.value))],
          );

    // Turnover by department (needs a numeric 0/1 status column).
    Panel turnoverPanel;
    if (dept == null || status == null) {
      turnoverPanel = Panel(title: 'Turnover by department', kind: PanelKind.vbars, unavailable: _missingFields(['department', 'status']));
    } else if (statusProfile?.isNumeric == true) {
      final g = (await _group(dept, [status], topN: 20))?[status];
      turnoverPanel = g == null
          ? Panel(title: 'Turnover by department', kind: PanelKind.vbars, unavailable: metricsError ?? 'Grouped results unavailable.')
          : Panel(title: 'Turnover by department', subtitle: 'Annual %', kind: PanelKind.vbars, items: [for (final e in g.entries.take(8)) BarItem(_abbr(e.key), e.value.mean * 100, fmtPct(e.value.mean * 100))]);
    } else {
      turnoverPanel = Panel(
        title: 'Turnover by department',
        kind: PanelKind.vbars,
        unavailable: 'The engine can only split turnover by department when the status column is numeric (1 = left, 0 = active).',
      );
    }

    // Department comparison table.
    Panel table;
    if (dept == null) {
      table = Panel(title: 'Department comparison', kind: PanelKind.table, unavailable: _missingFields(['department']));
    } else {
      final g = await _group(dept, [absence, scheduled, perf], topN: 20);
      final names = (deptCounts?.keys.toList() ?? g?.values.firstOrNull?.keys.toList() ?? [])..sort((a, b) => (deptCounts?[b] ?? 0).compareTo(deptCounts?[a] ?? 0));
      table = Panel(
        title: 'Department comparison',
        kind: PanelKind.table,
        columns: ['Department', 'Headcount', 'Absent.', 'Avg perf.'],
        rows: [
          for (final n in names.take(8))
            [
              n,
              fmtInt(deptCounts?[n]),
              (g?[absence]?[n] != null && (g?[scheduled]?[n]?.sum ?? 0) > 0) ? fmtPct(g![absence]![n]!.sum / g[scheduled]![n]!.sum * 100) : '—',
              g?[perf]?[n] != null ? fmtNum(g![perf]![n]!.mean) : '—',
            ],
        ],
      );
    }

    final panels = [headcountPanel, turnoverPanel, table];
    return DashboardData(module: module, kpis: kpis, trend: trend, panels: panels, metricsError: metricsError, context: _contextFrom(kpis, panels, trend), computedAt: DateTime.now());
  }

  String _abbr(String s) => s.length <= 6 ? s : '${s.substring(0, 5)}.';

  // ───────── Marketing ─────────

  Future<DashboardData> _marketing() async {
    final campaign = col('campaign'), channel = col('channel'), leads = col('leads'), impressions = col('impressions');
    final clicks = col('clicks'), reach = col('reach'), conversions = col('conversions'), spend = col('spend');
    final revenue = col('revenue'), newCustomers = col('newCustomers'), date = col('date');

    final s = await _sums([leads, impressions, clicks, reach, conversions, spend, revenue, newCustomers]);
    double? v(String? c) => c == null ? null : s[c];
    final tLeads = v(leads), tImpr = v(impressions), tClicks = v(clicks), tReach = v(reach), tConv = v(conversions);
    final tSpend = v(spend), tRev = v(revenue), tNew = v(newCustomers);

    // Weekly leads.
    List<BarItem>? weekly;
    if (date != null && leads != null) {
      final g = (await _group(date, [leads], topN: 100000))?[leads];
      if (g != null) {
        final w = byWeek(g.map((k, v) => MapEntry(k, v.sum)));
        if (w != null) {
          final last = w.length > 12 ? w.sublist(w.length - 12) : w;
          weekly = [for (var i = 0; i < last.length; i++) BarItem('W${i + 1}', last[i].value, fmtInt(last[i].value))];
        } else {
          final entries = g.entries.toList()..sort((a, b) => _natural(a.key, b.key));
          weekly = [for (final e in entries.take(12)) BarItem(e.key, e.value.sum, fmtInt(e.value.sum))];
        }
      }
    }

    final kpis = <Kpi>[
      tLeads == null ? Kpi.unavailable('Total Leads', _missingFields(['leads'])) : Kpi('Total Leads', fmtInt(tLeads), caption: 'Sum of ${leads!}'),
      tReach == null ? Kpi.unavailable('Campaign Reach', _missingFields(['reach'])) : Kpi('Campaign Reach', fmtCompact(tReach), caption: 'people reached'),
      (tClicks == null || tImpr == null || tImpr == 0) ? Kpi.unavailable('Click-Through Rate', _missingFields(['clicks', 'impressions'])) : Kpi('Click-Through Rate', (tClicks / tImpr * 100).toStringAsFixed(1), suffix: '%', caption: 'clicks ÷ impressions'),
      (tConv == null || tLeads == null || tLeads == 0) ? Kpi.unavailable('Conversion Rate', _missingFields(['conversions', 'leads'])) : Kpi('Conversion Rate', (tConv / tLeads * 100).toStringAsFixed(1), suffix: '%', caption: 'leads → customers'),
      (tSpend == null || tLeads == null || tLeads == 0) ? Kpi.unavailable('Cost Per Lead', _missingFields(['spend', 'leads'])) : Kpi('Cost Per Lead', fmtMoney(tSpend / tLeads, currency), caption: 'spend ÷ leads'),
      (tRev == null || tSpend == null || tSpend == 0) ? Kpi.unavailable('ROMI', _missingFields(['revenue', 'spend'])) : Kpi('ROMI', ((tRev - tSpend) / tSpend * 100).toStringAsFixed(0), suffix: '%', caption: 'return on spend'),
      (tSpend == null || tNew == null || tNew == 0) ? Kpi.unavailable('Customer Acquisition Cost', _missingFields(['spend', 'newCustomers'])) : Kpi('Customer Acquisition Cost', fmtMoney(tSpend / tNew, currency), caption: 'spend ÷ new customers'),
    ];

    final trend = weekly == null
        ? Panel(title: 'Weekly leads', kind: PanelKind.series, unavailable: date == null ? _missingFields(['date']) : (metricsError ?? 'Leads couldn’t be grouped by date.'))
        : Panel(title: 'Weekly leads', subtitle: 'All channels', kind: PanelKind.series, items: weekly);

    // Channel panels.
    Panel leadsByChannel, cplByChannel;
    if (channel == null || leads == null) {
      leadsByChannel = Panel(title: 'Leads by channel', kind: PanelKind.hbars, unavailable: _missingFields(['channel', 'leads']));
      cplByChannel = Panel(title: 'Cost per lead by channel', kind: PanelKind.vbars, unavailable: _missingFields(['channel', 'spend']));
    } else {
      final g = await _group(channel, [leads, spend], topN: 20);
      final gl = g?[leads];
      leadsByChannel = gl == null
          ? Panel(title: 'Leads by channel', kind: PanelKind.hbars, unavailable: metricsError ?? 'Grouped results unavailable.')
          : Panel(title: 'Leads by channel', subtitle: 'Leads', kind: PanelKind.hbars, items: [for (final e in gl.entries.take(8)) BarItem(e.key, e.value.sum, fmtInt(e.value.sum))]);
      final gs = spend == null ? null : g?[spend];
      cplByChannel = (gl == null || gs == null)
          ? Panel(title: 'Cost per lead by channel', kind: PanelKind.vbars, unavailable: spend == null ? _missingFields(['spend']) : (metricsError ?? 'Grouped results unavailable.'))
          : Panel(
              title: 'Cost per lead by channel',
              subtitle: currency,
              kind: PanelKind.vbars,
              items: [
                for (final e in gl.entries.take(8))
                  if (e.value.sum > 0 && gs[e.key] != null) BarItem(_abbr(e.key), gs[e.key]!.sum / e.value.sum, fmtNum(gs[e.key]!.sum / e.value.sum, decimals: 0)),
              ],
            );
    }

    // Campaign table.
    Panel table;
    if (campaign == null) {
      table = Panel(title: 'Campaign performance', kind: PanelKind.table, unavailable: _missingFields(['campaign']));
    } else {
      final g = await _group(campaign, [leads, clicks, impressions, spend, revenue], topN: 20);
      final names = g?[leads]?.keys.toList() ?? (profile.column(campaign)?.topCategories.keys.toList() ?? []);
      table = Panel(
        title: 'Campaign performance',
        kind: PanelKind.table,
        columns: ['Campaign', 'Leads', 'CTR', 'ROMI'],
        rows: [
          for (final n in names.take(6))
            [
              n,
              g?[leads]?[n] != null ? fmtInt(g![leads]![n]!.sum) : '—',
              (g?[clicks]?[n] != null && (g?[impressions]?[n]?.sum ?? 0) > 0) ? fmtPct(g![clicks]![n]!.sum / g[impressions]![n]!.sum * 100) : '—',
              (g?[revenue]?[n] != null && (g?[spend]?[n]?.sum ?? 0) > 0) ? fmtPct((g![revenue]![n]!.sum - g[spend]![n]!.sum) / g[spend]![n]!.sum * 100, decimals: 0) : '—',
            ],
        ],
        note: g == null && metricsError != null ? 'Grouped results unavailable: $metricsError' : null,
      );
    }

    final panels = [leadsByChannel, cplByChannel, table];
    return DashboardData(module: module, kpis: kpis, trend: trend, panels: panels, metricsError: metricsError, context: _contextFrom(kpis, panels, trend), computedAt: DateTime.now());
  }

  static int _natural(String a, String b) {
    final na = int.tryParse(a.replaceAll(RegExp(r'\D'), ''));
    final nb = int.tryParse(b.replaceAll(RegExp(r'\D'), ''));
    if (na != null && nb != null && na != nb) return na.compareTo(nb);
    return a.compareTo(b);
  }
}
