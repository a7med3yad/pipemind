import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_de_finale_desktop_app/core/app_state.dart';
import 'package:project_de_finale_desktop_app/core/modules.dart';
import 'package:project_de_finale_desktop_app/core/theme.dart';
import 'package:project_de_finale_desktop_app/main.dart';
import 'package:project_de_finale_desktop_app/screens/copilot_screen.dart';

/// Renders every screen at the design's 1440×900 size. Network calls fail in
/// tests, so this checks layout and error states, not live data.
void main() {
  setUp(() => useGoogleFonts = false);

  Future<AppState> pumpApp(WidgetTester tester, {bool signedIn = true}) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(signedIn
        ? {
            'token': 'test-token',
            'tokenExpiresAt': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
            'user': jsonEncode({'id': '1', 'email': 'tester@example.com', 'displayName': 'Test User', 'createdAt': null}),
          }
        : {});
    final prefs = await SharedPreferences.getInstance();
    final state = AppState(prefs);
    await tester.pumpWidget(ChangeNotifierProvider.value(value: state, child: const ZAnalystApp()));
    await tester.pump(const Duration(milliseconds: 300));
    return state;
  }

  testWidgets('sign in screen renders', (tester) async {
    await pumpApp(tester, signedIn: false);
    expect(find.text('Welcome back'), findsOneWidget);
    await tester.tap(find.text('Create an account'));
    await tester.pump();
    expect(find.text('Create your account'), findsOneWidget);
  });

  testWidgets('chat renders code and tables from Markdown', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: RichAnswer(
      '```python\nprint(1)\n```\n| Metric | Score |\n| --- | ---: |\n| F1 | 0.9 |',
    ))));
    expect(find.text('print(1)'), findsOneWidget);
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('0.9'), findsOneWidget);
  });

  testWidgets('every signed-in screen renders without layout errors', (tester) async {
    final s = await pumpApp(tester);
    expect(find.text('Welcome back'), findsOneWidget);
    final autoMl = find.text('AutoML').first;
    final trainedModels = find.text('Trained Models').first;
    expect(tester.getTopLeft(autoMl).dy, lessThan(tester.getTopLeft(trainedModels).dy));
    for (final route in AppRoute.values) {
      s.go(route, module: AnalyticsModule.sales);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }
    for (final m in AnalyticsModule.values) {
      s.go(AppRoute.dashboard, module: m);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
    }
  });
}
