import '../models/models.dart';

enum FieldKind { date, numeric, category }

class DashboardField {
  const DashboardField(
    this.key,
    this.label, {
    required this.kind,
    required this.hint,
  });

  final String key;
  final String label;
  final FieldKind kind;
  final String hint;
}

class KpiSpec {
  const KpiSpec(this.name, this.fields, this.basis, {this.alwaysReady = false});
  final String name;

  /// Field keys the panel/KPI uses (any mapped key enables it unless empty).
  final List<String> fields;
  final String basis;
  final bool alwaysReady;
}

/// Generic analytical roles used to configure the Dashboard for any tabular dataset.
/// All fields are optional — PipeMind auto-detects sensible defaults from the profile.
const List<DashboardField> dashboardFields = [
  DashboardField(
    'dateColumn',
    'Date / Time column',
    kind: FieldKind.date,
    hint: 'Used for time-series trends and period-over-period growth.',
  ),
  DashboardField(
    'primaryMetric',
    'Primary metric',
    kind: FieldKind.numeric,
    hint: 'Main numeric column summarized in KPIs and charts.',
  ),
  DashboardField(
    'secondaryMetric',
    'Secondary metric',
    kind: FieldKind.numeric,
    hint: 'Additional numeric column for comparison and summary tables.',
  ),
  DashboardField(
    'groupBy',
    'Group by (category)',
    kind: FieldKind.category,
    hint: 'Categorical column for bar breakdowns and summary tables.',
  ),
  DashboardField(
    'secondaryGroup',
    'Secondary category',
    kind: FieldKind.category,
    hint: 'Optional second category for distribution share charts.',
  ),
];

const List<KpiSpec> dashboardCapabilities = [
  KpiSpec('Dataset overview', [], 'Rows, columns & completeness', alwaysReady: true),
  KpiSpec('Primary metric summary', ['primaryMetric'], 'Primary metric'),
  KpiSpec('Metric comparison', ['secondaryMetric'], 'Secondary metric'),
  KpiSpec('Time trend & growth', ['dateColumn'], 'Date / Time column'),
  KpiSpec('Category breakdown', ['groupBy'], 'Group by (category)'),
  KpiSpec('Distribution share', ['secondaryGroup', 'groupBy'], 'Category column'),
];

const List<String> copilotSuggestions = [
  'Summarize this dataset',
  'What are the key trends and patterns?',
  'Which categories stand out?',
  'Are there any anomalies or quality issues?',
];

// ─────────────── Automatic column detection ───────────────

final _idNameRe = RegExp(r'(^id$|_id$|^index$|uuid|guid|^key$)', caseSensitive: false);
final _dateNameRe = RegExp(r'(date|time|timestamp|created|updated|month|year|day|week|period)', caseSensitive: false);
final _preferredMetricRe = RegExp(
  r'(amount|revenue|sales|total|price|value|cost|spend|profit|salary|income|score|rating|rate|count|qty|quantity|units|leads|clicks|conversions|charges|tenure)',
  caseSensitive: false,
);

bool isLikelyIdentifier(ColumnProfile c) {
  final role = (c.semanticRole ?? '').toLowerCase();
  if (role == 'identifier') return true;
  return _idNameRe.hasMatch(c.name.trim());
}

bool isLikelyDate(ColumnProfile c) {
  final t = c.type.toLowerCase();
  final role = (c.semanticRole ?? '').toLowerCase();
  if (t == 'datetime' || role == 'datetime') return true;
  if (!c.isNumeric && _dateNameRe.hasMatch(c.name)) return true;
  return false;
}

enum MatchQuality { auto, partial, none }

class FieldMatch {
  FieldMatch(this.column, this.quality);
  final String? column;
  final MatchQuality quality;
}

/// Automatically suggests generic dashboard roles for any dataset from its profile.
Map<String, FieldMatch> suggestMappingFromProfile(DatasetProfile profile, {List<String>? columns}) {
  final colNames = (columns != null && columns.isNotEmpty)
      ? columns
      : profile.columns.map((c) => c.name).toList();
  final byName = {for (final c in profile.columns) c.name: c};
  final used = <String>{};
  final result = <String, FieldMatch>{};

  ColumnProfile? colProfile(String name) => byName[name];

  // 1. Date / Time column
  String? dateCol;
  for (final name in colNames) {
    final p = colProfile(name);
    if (p != null && isLikelyDate(p)) {
      dateCol = name;
      break;
    }
  }
  if (dateCol != null) {
    used.add(dateCol);
    result['dateColumn'] = FieldMatch(dateCol, MatchQuality.auto);
  }

  // 2. Numeric metrics (excluding constant & identifier columns first)
  final numericCandidates = <ColumnProfile>[];
  for (final name in colNames) {
    if (used.contains(name)) continue;
    final p = colProfile(name);
    if (p != null && p.isNumeric && !p.isConstant) {
      numericCandidates.add(p);
    }
  }
  numericCandidates.sort((a, b) {
    int score(ColumnProfile c) {
      var s = 0;
      if (!isLikelyIdentifier(c)) s += 100;
      if ((c.semanticRole ?? '').toLowerCase() == 'currency') s += 40;
      if (_preferredMetricRe.hasMatch(c.name)) s += 20;
      if (c.missingPercentage < 20) s += 10;
      if (c.uniqueCount > 1) s += 5;
      return s;
    }
    return score(b).compareTo(score(a));
  });

  final nonIdNumeric = numericCandidates.where((c) => !isLikelyIdentifier(c)).toList();
  final rankedNumeric = nonIdNumeric.isNotEmpty ? nonIdNumeric : numericCandidates;

  if (rankedNumeric.isNotEmpty) {
    final p1 = rankedNumeric.first;
    used.add(p1.name);
    result['primaryMetric'] = FieldMatch(p1.name, MatchQuality.auto);
  }
  if (rankedNumeric.length >= 2) {
    final p2 = rankedNumeric[1];
    used.add(p2.name);
    result['secondaryMetric'] = FieldMatch(p2.name, MatchQuality.auto);
  }

  // 3. Categorical group-by columns (sweet-spot cardinality 2..25 first)
  final catCandidates = <ColumnProfile>[];
  for (final name in colNames) {
    if (used.contains(name)) continue;
    final p = colProfile(name);
    if (p == null || p.isNumeric || p.isConstant) continue;
    if (isLikelyDate(p) || isLikelyIdentifier(p)) continue;
    if (p.uniqueCount < 2) continue;
    catCandidates.add(p);
  }
  catCandidates.sort((a, b) {
    int score(ColumnProfile c) {
      var s = 0;
      if (!c.isHighCardinality) s += 50;
      if (c.uniqueCount >= 2 && c.uniqueCount <= 15) {
        s += 40;
      } else if (c.uniqueCount <= 30) {
        s += 20;
      }
      if (c.missingPercentage < 20) s += 10;
      return s;
    }
    return score(b).compareTo(score(a));
  });

  if (catCandidates.isNotEmpty) {
    final g1 = catCandidates.first;
    used.add(g1.name);
    result['groupBy'] = FieldMatch(g1.name, g1.isHighCardinality ? MatchQuality.partial : MatchQuality.auto);
  }
  if (catCandidates.length >= 2) {
    final g2 = catCandidates[1];
    used.add(g2.name);
    result['secondaryGroup'] = FieldMatch(g2.name, g2.isHighCardinality ? MatchQuality.partial : MatchQuality.auto);
  }

  for (final f in dashboardFields) {
    result.putIfAbsent(f.key, () => FieldMatch(null, MatchQuality.none));
  }
  return result;
}

/// Converts suggested or saved field mapping to a plain key -> column map.
Map<String, String> defaultMappingFromProfile(DatasetProfile profile, {List<String>? columns}) {
  final sug = suggestMappingFromProfile(profile, columns: columns);
  return {
    for (final e in sug.entries)
      if (e.value.column != null) e.key: e.value.column!,
  };
}
