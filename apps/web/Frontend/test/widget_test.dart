import 'package:flutter_test/flutter_test.dart';
import 'package:project_de_finale_desktop_app/core/dashboard_engine.dart';
import 'package:project_de_finale_desktop_app/core/format.dart';
import 'package:project_de_finale_desktop_app/core/modules.dart';
import 'package:project_de_finale_desktop_app/models/models.dart';

void main() {
  test('number formatting', () {
    expect(fmtInt(12480), '12,480');
    expect(fmtCompact(8450000), '8.45M');
    expect(fmtCompact(742000), '742K');
  });

  test('auto-detects roles for an arbitrary non-business dataset (Iris)', () {
    final profile = DatasetProfile.fromJson({
      'row_count': 150,
      'column_count': 5,
      'duplicate_rows': 1,
      'columns': {
        'sepal_length': {'name': 'sepal_length', 'type': 'numeric', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 35, 'mean': 5.84, 'min': 4.3, 'max': 7.9},
        'sepal_width': {'name': 'sepal_width', 'type': 'numeric', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 23, 'mean': 3.05, 'min': 2.0, 'max': 4.4},
        'petal_length': {'name': 'petal_length', 'type': 'numeric', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 43, 'mean': 3.76, 'min': 1.0, 'max': 6.9},
        'petal_width': {'name': 'petal_width', 'type': 'numeric', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 22, 'mean': 1.20, 'min': 0.1, 'max': 2.5},
        'species': {
          'name': 'species',
          'type': 'categorical',
          'missing_count': 0,
          'missing_percentage': 0,
          'unique_count': 3,
          'top_categories': {'setosa': 50, 'versicolor': 50, 'virginica': 50},
        },
      },
    });
    final m = suggestMappingFromProfile(profile);
    expect(m['dateColumn']!.column, isNull);
    expect(m['primaryMetric']!.column, 'sepal_length');
    expect(m['secondaryMetric']!.column, 'sepal_width');
    expect(m['groupBy']!.column, 'species');
  });

  test('auto-detects roles for a transactional dataset with currency & dates', () {
    final profile = DatasetProfile.fromJson({
      'row_count': 100,
      'column_count': 5,
      'duplicate_rows': 0,
      'columns': {
        'OrderID': {'name': 'OrderID', 'type': 'categorical', 'semantic_role': 'identifier', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 100},
        'Order_Date': {'name': 'Order_Date', 'type': 'categorical', 'semantic_role': 'datetime', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 30},
        'Total Amount': {'name': 'Total Amount', 'type': 'numeric', 'semantic_role': 'currency', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 90, 'mean': 250.0},
        'Qty': {'name': 'Qty', 'type': 'numeric', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 10, 'mean': 2.5},
        'Region': {'name': 'Region', 'type': 'categorical', 'missing_count': 0, 'missing_percentage': 0, 'unique_count': 4},
      },
    });
    final m = suggestMappingFromProfile(profile);
    expect(m['dateColumn']!.column, 'Order_Date');
    expect(m['primaryMetric']!.column, 'Total Amount');
    expect(m['secondaryMetric']!.column, 'Qty');
    expect(m['groupBy']!.column, 'Region');
  });

  test('monthly bucketing and period change', () {
    final s = DashboardEngine.byMonth({'2025-07-03': 10, '2025-07-20 00:00:00': 5, '2025-08-01': 30})!;
    expect(s.length, 2);
    expect(s.first.value, 15);
    expect(DashboardEngine.periodChange(s)!.pct, 100);
  });
}
