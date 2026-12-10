import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_de_finale_desktop_app/core/app_state.dart';
import 'package:project_de_finale_desktop_app/core/modules.dart';
import 'package:project_de_finale_desktop_app/core/theme.dart';
import 'package:project_de_finale_desktop_app/main.dart';
import 'fake_backend_test.dart' as fb;

/// Every screen at the design's phone size (390×844), in both themes,
/// with real-shaped API data. Fails on any layout overflow.
void main() {
  setUp(() => useGoogleFonts = false);

  for (final theme in ['dark', 'light']) {
    testWidgets('phone layout renders every screen ($theme)', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues({
        'theme': theme,
        'token': 't',
        'tokenExpiresAt': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
        'user': jsonEncode({'id': 'u1', 'email': 'tester@example.com', 'displayName': 'Test User', 'createdAt': null}),
      });
      final prefs = await SharedPreferences.getInstance();
      final s = AppState(prefs, httpClient: fb.fakeBackend());
      await tester.pumpWidget(ChangeNotifierProvider.value(value: s, child: const ZAnalystApp()));

      Future<void> settle() async {
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
        await tester.pump(const Duration(milliseconds: 500));
      }

      await settle();
      expect(find.text('Start a new analysis'), findsOneWidget);
      expect(find.text('Dashboards'), findsWidgets); // bottom tab bar

      await tester.runAsync(() => s.openDataset(fb.dsId));
      s.go(AppRoute.upload);
      await settle();
      expect(find.text('Step 1 of 4 · Choose module & file'), findsOneWidget);

      s.go(AppRoute.profile);
      await settle();
      expect(find.text('Data quality'), findsOneWidget);
      expect(find.text('92'), findsOneWidget);

      s.go(AppRoute.mapping);
      await settle();
      await tester.tap(find.text('Customer'));
      await settle();
      expect(find.text('Which column holds the customer?'), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      await settle();
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Calculate KPIs'));
      await settle();
      await settle();
      expect(s.route, AppRoute.dashboard);
      expect(find.text('EGP 8.45M'), findsOneWidget);

      for (final r in [AppRoute.copilot, AppRoute.reports, AppRoute.settings]) {
        s.go(r);
        await settle();
      }
      expect(find.text('More'), findsWidgets);
      s.go(AppRoute.dashboard, module: AnalyticsModule.marketing);
      await settle();

      s.signOut();
      await settle();
      expect(find.text('Sign in'), findsOneWidget);
    });
  }
}
