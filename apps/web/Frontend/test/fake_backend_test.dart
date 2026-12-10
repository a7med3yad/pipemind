import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_de_finale_desktop_app/core/app_state.dart';
import 'package:project_de_finale_desktop_app/core/theme.dart';
import 'package:project_de_finale_desktop_app/main.dart';

/// A fake TheAnalyst API returning payloads in the same shapes as the real
/// backend (camelCase DTOs, the Python service's snake_case profile/metrics).
const dsId = _dsId;
const _dsId = '11111111-1111-1111-1111-111111111111';

Map<String, dynamic> _col(String name, String type, int unique, {int missing = 0, double? mean, Map<String, int>? top, String? role}) => {
      'name': name,
      'type': type,
      'semantic_role': role,
      'missing_count': missing,
      'missing_percentage': missing / 12480 * 100,
      'unique_count': unique,
      'mean': mean,
      'min': mean == null ? null : 1.0,
      'max': mean == null ? null : 999.0,
      'top_categories': top,
      'is_constant': false,
      'is_high_cardinality': false,
    };

final _profile = {
  'row_count': 12480,
  'column_count': 9,
  'duplicate_rows': 23,
  'columns': {
    'OrderID': _col('OrderID', 'categorical', 9812, role: 'identifier'),
    'Order_Date': _col('Order_Date', 'categorical', 92, role: 'datetime'),
    'Product_Name': _col('Product_Name', 'categorical', 148, missing: 25, top: {'Wireless Mouse': 900, 'USB-C Hub 7-in-1': 700}),
    'Category': _col('Category', 'categorical', 7, missing: 50, top: {'Electronics': 4000, 'Accessories': 3000, 'Office': 2000, 'Home': 1500, 'Toys': 900, 'Garden': 600, 'Books': 480}),
    'Qty': _col('Qty', 'numeric', 41, mean: 3.1),
    'Unit_Price': _col('Unit_Price', 'numeric', 312, mean: 24.9),
    'Total Amount': _col('Total Amount', 'numeric', 4207, mean: 677.08, role: 'currency'),
    'Region': _col('Region', 'categorical', 5, missing: 214, top: {'Cairo': 4600, 'Alexandria': 3300, 'Giza': 2100, 'Delta': 1500, 'Upper Egypt': 766}),
    'Customer_No': _col('Customer_No', 'categorical', 2644, missing: 387),
  },
};

final _quality = {
  'score': 92,
  'issues': [
    {'severity': 'warning', 'column': null, 'issue': 'Dataset has 23 duplicate rows (0.2%).', 'recommendation': 'Consider removing duplicate rows.'},
    {'severity': 'info', 'column': 'Region', 'issue': 'Column has 214 missing values (1.7%).', 'recommendation': 'Impute missing values or drop rows/column.'},
  ],
};

final _dataset = {
  'id': _dsId,
  'name': 'sales_q3_orders',
  'description': null,
  'originalFileName': 'sales_q3_orders.xlsx',
  'fileFormat': 'xlsx',
  'fileSizeBytes': 2400000,
  'status': 'Ready',
  'rowCount': 12480,
  'columnCount': 9,
  'createdAt': '2026-11-20T10:00:00Z',
  'updatedAt': '2026-11-20T12:00:00Z',
};

Map<String, dynamic> _metrics(Map<String, dynamic> req) {
  final types = List<String>.from(req['metricTypes']);
  final values = List<String>.from(req['valueColumns']);
  final by = req['groupBy'] as String?;
  final out = <String, dynamic>{};
  if (types.contains('numeric_summary')) {
    out['numeric_summary'] = {
      for (final v in values) v: {'sum': v == 'Total Amount' ? 8450000.0 : 38700.0, 'mean': 1.0, 'median': 1.0, 'min': 0.0, 'max': 1.0, 'count': 12480},
    };
  }
  if ((types.contains('group_aggregation') || types.contains('group_counts')) && by != null) {
    List<String> labels;
    if (by == 'Order_Date') {
      labels = [for (var m = 0; m < 12; m++) for (var d = 1; d <= 28; d += 9) DateTime(2024, 10 + m, d).toIso8601String().substring(0, 10)];
    } else if (by == 'Region') {
      labels = ['Cairo', 'Alexandria', 'Giza', 'Delta', 'Upper Egypt'];
    } else if (by == 'Category') {
      labels = ['Electronics', 'Accessories', 'Office', 'Home', 'Toys', 'Garden', 'Books'];
    } else {
      labels = ['Wireless Mouse', 'USB-C Hub 7-in-1', '27″ Monitor', 'Mechanical Keyboard', 'Laptop Stand'];
    }
    if (types.contains('group_counts')) {
      out['group_counts'] = {
        'labels': labels,
        'counts': [for (var i = 0; i < labels.length; i++) 630 - i],
      };
    }
    if (types.contains('group_aggregation')) {
      out['group_aggregation'] = {
        for (final v in values)
          v: {
            'labels': labels,
            'sum': [for (var i = 0; i < labels.length; i++) (v == 'Qty' ? 2000.0 : 600000.0) - i * 10],
            'mean': [for (var i = 0; i < labels.length; i++) 5.0],
            'count': [for (var i = 0; i < labels.length; i++) 100],
          },
      };
    }
  }
  return out;
}

http.Client fakeBackend() => MockClient((req) async {
      final p = req.url.path;
      http.Response json(Object body, [int code = 200]) => http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});
      if (p == '/health' || p == '/health/ready') return http.Response('Healthy', 200);
      if (p == '/api/v1/auth/me') return json({'id': 'u1', 'email': 'tester@example.com', 'displayName': 'Test User', 'createdAt': '2026-01-01T00:00:00Z'});
      if (p == '/api/v1/datasets' && req.method == 'GET') {
        return json({'items': [_dataset], 'page': 1, 'pageSize': 100, 'totalCount': 1, 'totalPages': 1, 'hasNext': false, 'hasPrevious': false});
      }
      if (p == '/api/v1/datasets/$_dsId') return json({..._dataset, 'schema': null, 'profile': _profile, 'quality': _quality, 'errorMessage': null});
      if (p.endsWith('/profile')) return json(_profile);
      if (p.endsWith('/quality')) return json(_quality);
      if (p.endsWith('/schema')) return json({'columns': null, 'dtypes': null, 'numericColumns': null, 'categoricalColumns': null, 'rowCount': 12480, 'columnCount': 9});
      if (p.endsWith('/preview')) return json({'rows': 12480, 'columns': 9, 'columnNames': null, 'dtypes': null, 'page': 1, 'pageSize': 20});
      if (p.endsWith('/cleaning-plans')) return json([]);
      if (p.endsWith('/versions')) {
        return json([
          {'id': 'v1', 'versionNumber': 1, 'changeDescription': 'Original upload', 'fileSizeBytes': 2400000, 'rowCount': 12480, 'columnCount': 9, 'createdAt': '2026-11-20T10:00:00Z'}
        ]);
      }
      if (p.endsWith('/anomalies') && req.method == 'GET') return json({'message': 'No anomaly analysis yet.'}, 404);
      if (p.endsWith('/metrics') && req.method == 'POST') return json(_metrics(jsonDecode(req.body)));
      if (p.endsWith('/insights')) return json({'profile': _profile, 'metrics': null, 'anomalies': null, 'quality': _quality});
      if (p == '/api/v1/conversations') return json({'items': [], 'page': 1, 'pageSize': 100, 'totalCount': 0, 'hasNext': false});
      if (p.endsWith('/reports')) return json([]);
      return json({'detail': 'not faked: ${req.method} $p'}, 404);
    });

void main() {
  setUp(() => useGoogleFonts = false);

  testWidgets('screens render real-shaped API data', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({
      'token': 't',
      'tokenExpiresAt': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
      'user': jsonEncode({'id': 'u1', 'email': 'tester@example.com', 'displayName': 'Test User', 'createdAt': null}),
    });
    final prefs = await SharedPreferences.getInstance();
    final s = AppState(prefs, httpClient: fakeBackend());
    await tester.pumpWidget(ChangeNotifierProvider.value(value: s, child: const ZAnalystApp()));

    Future<void> settle() async {
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    // Home: recent sessions from GET /datasets.
    expect(find.text('AutoML Experiments'), findsWidgets);
    expect(find.text('Trained Models'), findsWidgets);
    expect(find.text('sales_q3_orders.xlsx'), findsWidgets);
    expect(find.text('Results available'), findsOneWidget);

    await tester.runAsync(() => s.openDataset(_dsId));
    s.go(AppRoute.profile);
    await settle();
    expect(find.text('12,480'), findsOneWidget);
    expect(find.text('Total Amount'), findsOneWidget);
    expect(find.textContaining('Duplicate records'), findsOneWidget);

    s.go(AppRoute.mapping);
    await settle();
    expect(find.text('Dataset roles'), findsOneWidget);
    expect(find.textContaining('detected 5 of 5'), findsOneWidget);

    await tester.ensureVisible(find.text('Build dashboard'));
    await tester.pump();
    await tester.tap(find.text('Build dashboard'));
    await settle();
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
    await settle();
    expect(s.route, AppRoute.dashboard);
    expect(find.text('EGP 8.45M'), findsOneWidget);
    expect(find.text('Total Amount over time'), findsOneWidget);
    expect(find.text('Total Amount by Category'), findsOneWidget);
    expect(find.text('Region share'), findsOneWidget);
    expect(find.text('Breakdown by Category'), findsOneWidget);

    s.go(AppRoute.copilot);
    await settle();
    expect(find.text('Context in use'), findsOneWidget);
    expect(find.text('Total Amount'), findsOneWidget);

    s.go(AppRoute.reports);
    await settle();
    expect(find.text('No reports yet'), findsOneWidget);
  });
}
