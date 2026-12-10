import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../api/api_client.dart';
import '../models/models.dart';
import '../platform/navigation.dart';
import 'dashboard_engine.dart';
import 'modules.dart';

enum AppRoute { home, datasets, automl, upload, profile, mapping, dashboard, experiments, models, copilot, reports, settings }

/// On Windows the app talks to the hosted API. In the browser it talks to the
/// address it was served from: the API only accepts browser calls from its own
/// domain, so the web build must be hosted there or behind a proxy
/// (tool/serve_web.dart).
String get defaultBaseUrl {
  const configured = String.fromEnvironment('API_BASE_URL');
  if (configured.isNotEmpty) return configured;
  return kIsWeb ? '${Uri.base.origin}/api' : 'https://pipemind.duckdns.org/api';
}

/// App-wide state: session, navigation, the dataset being worked on and
/// client-side preferences (the backend has no settings API).
class AppState extends ChangeNotifier {
  AppState(this._prefs, {http.Client? httpClient}) {
    api = ZAnalystApi(
      baseUrl: kIsWeb ? defaultBaseUrl : (_prefs.getString('baseUrl') ?? defaultBaseUrl),
      onUnauthorized: _handleUnauthorized,
      onTokenRefreshed: _handleTokenRefreshed,
      client: httpClient,
    );
    route = _routeFromPath();
    _stopNavigation = listenForNavigation(() {
      route = _routeFromPath();
      notifyListeners();
    });
    _restore();
  }

  final SharedPreferences _prefs;
  late final ZAnalystApi api;
  late final void Function() _stopNavigation;

  @override
  void dispose() {
    _stopNavigation();
    api.close();
    super.dispose();
  }

  // ───────── Session ─────────
  UserDto? user;
  DateTime? tokenExpiresAt;
  bool get signedIn => api.token != null && user != null;
  bool sessionExpired = false;

  void _restore() {
    final token = _prefs.getString('token');
    final refreshToken = _prefs.getString('refreshToken');
    final exp = DateTime.tryParse(_prefs.getString('tokenExpiresAt') ?? '');
    final userJson = _prefs.getString('user');
    if (token != null && exp != null && (exp.isAfter(DateTime.now()) || (refreshToken != null && refreshToken.isNotEmpty)) && userJson != null) {
      api.token = token;
      api.refreshToken = refreshToken;
      api.tokenExpiresAt = exp;
      tokenExpiresAt = exp;
      user = UserDto.fromJson(jsonDecode(userJson));
      _refreshUser(token);
    } else if (token != null) {
      sessionExpired = true;
      _prefs.remove('token');
      _prefs.remove('refreshToken');
    }
    currentDatasetId = _prefs.getString('currentDatasetId');
    module = moduleFromTag(_prefs.getString('module')) ?? AnalyticsModule.sales;
  }

  Future<void> signIn(String email, String password, {required bool remember}) async {
    final res = await api.login(email: email, password: password);
    _applyAuth(res, remember);
  }

  Future<void> register(String name, String email, String password) async {
    final res = await api.register(email: email, password: password, displayName: name);
    _applyAuth(res, true);
  }

  void _applyAuth(AuthResponse res, bool remember) {
    api.token = res.token;
    api.refreshToken = res.refreshToken;
    user = res.user;
    api.tokenExpiresAt = res.expiresAt;
    tokenExpiresAt = res.expiresAt;
    sessionExpired = false;
    if (remember) {
      _prefs.setString('token', res.token);
      if (res.refreshToken != null) _prefs.setString('refreshToken', res.refreshToken!);
      _prefs.setString('tokenExpiresAt', res.expiresAt.toIso8601String());
      _prefs.setString('user', jsonEncode(res.user.toJson()));
    } else {
      _prefs.remove('token');
      _prefs.remove('refreshToken');
    }
    notifyListeners();
    refreshDatasets();
    checkHealth();
  }

  void _handleTokenRefreshed(AuthResponse res) {
    api.token = res.token;
    api.refreshToken = res.refreshToken;
    api.tokenExpiresAt = res.expiresAt;
    tokenExpiresAt = res.expiresAt;
    user = res.user;
    if (_prefs.containsKey('token')) {
      _prefs.setString('token', res.token);
      if (res.refreshToken != null) _prefs.setString('refreshToken', res.refreshToken!);
      _prefs.setString('tokenExpiresAt', res.expiresAt.toIso8601String());
      _prefs.setString('user', jsonEncode(res.user.toJson()));
    }
    notifyListeners();
  }

  void signOut({bool expired = false}) {
    if (!expired && api.token != null) {
      api.logout().catchError((_) {});
    }
    api.token = null;
    api.refreshToken = null;
    api.tokenExpiresAt = null;
    tokenExpiresAt = null;
    user = null;
    sessionExpired = expired;
    datasets = [];
    currentDataset = null;
    dashboards.clear();
    dashboardInsights.clear();
    currentDatasetId = null;
    _prefs.remove('currentDatasetId');
    _prefs.remove('token');
    _prefs.remove('refreshToken');
    _prefs.remove('tokenExpiresAt');
    _prefs.remove('user');
    notifyListeners();
  }

  String? selectedModelId;

  void openModel(String modelId) {
    selectedModelId = modelId;
    go(AppRoute.models);
  }

  String? selectedExperimentId;
  String? experimentDatasetId;
  void openExperiments({String? datasetId, String? experimentId}) {
    experimentDatasetId = datasetId;
    selectedExperimentId = experimentId;
    go(AppRoute.automl);
  }

  Future<void> _refreshUser(String token) async {
    try {
      final refreshed = await api.me();
      if (api.token != token) return;
      user = refreshed;
      notifyListeners();
    } on ApiException {
      // Keep a valid cached profile when the server is temporarily unavailable.
    }
  }

  void _handleUnauthorized() {
    if (signedIn) signOut(expired: true);
  }

  // ───────── Navigation ─────────
  AppRoute route = AppRoute.home;
  AnalyticsModule module = AnalyticsModule.sales;
  String searchQuery = '';

  /// Question handed to the Copilot screen from elsewhere (Home, dashboards).
  String? copilotDraft;

  void askCopilot(String question) {
    copilotDraft = question;
    go(AppRoute.copilot);
  }

  static AppRoute _routeFromPath() {
    final path = currentPath;
    return AppRoute.values.firstWhere((route) => path == '/${route.name}', orElse: () => AppRoute.home);
  }

  void go(AppRoute r, {AnalyticsModule? module}) {
    route = r;
    pushPath(r == AppRoute.home ? '/' : '/${r.name}');
    if (module != null) setModule(module, notify: false);
    notifyListeners();
  }

  void setModule(AnalyticsModule m, {bool notify = true}) {
    module = m;
    _prefs.setString('module', m.tag);
    if (notify) notifyListeners();
  }

  void setSearch(String q) {
    searchQuery = q;
    notifyListeners();
  }

  // ───────── Datasets ─────────
  List<Dataset> datasets = [];
  bool datasetsLoading = false;
  String? datasetsError;

  String? currentDatasetId;
  Dataset? currentDataset;

  Future<void> refreshDatasets() async {
    final token = api.token;
    datasetsLoading = true;
    datasetsError = null;
    notifyListeners();
    try {
      final all = <Dataset>[];
      var page = 1;
      while (true) {
        final r = await api.listDatasets(page: page, pageSize: 100);
        if (token != api.token) return;
        all.addAll(r.items);
        if (!r.hasNext) break;
        page++;
      }
      all.sort((a, b) => (b.lastActivity ?? DateTime(0)).compareTo(a.lastActivity ?? DateTime(0)));
      datasets = all;
    } on ApiException catch (e) {
      if (token == api.token) datasetsError = e.message;
    } finally {
      datasetsLoading = false;
      notifyListeners();
    }
  }

  AnalyticsModule? savedModuleOf(Dataset d) => moduleFromDescription(d.description) ?? _moduleOverride(d.id);

  AnalyticsModule moduleOf(Dataset d) => savedModuleOf(d) ?? AnalyticsModule.sales;

  AnalyticsModule? _moduleOverride(String datasetId) => moduleFromTag(_prefs.getString('module:$datasetId'));

  Future<Dataset> openDataset(String id, {AppRoute? goTo}) async {
    final d = await api.getDataset(id);
    selectDataset(d);
    if (goTo != null) go(goTo);
    return d;
  }

  void selectDataset(Dataset d) {
    currentDataset = d;
    currentDatasetId = d.id;
    _prefs.setString('currentDatasetId', d.id);
    module = moduleOf(d);
    final i = datasets.indexWhere((x) => x.id == d.id);
    if (i >= 0) {
      datasets[i] = d;
    } else {
      datasets.insert(0, d);
    }
    notifyListeners();
  }

  Future<Dataset?> reloadCurrentDataset() async {
    final id = currentDatasetId;
    if (id == null) return null;
    try {
      final d = await api.getDataset(id);
      selectDataset(d);
      return d;
    } on ApiException catch (e) {
      if (e.isNotFound) {
        currentDataset = null;
        currentDatasetId = null;
        _prefs.remove('currentDatasetId');
        notifyListeners();
      }
      rethrow;
    }
  }

  void forgetDataset(String id) {
    datasets.removeWhere((d) => d.id == id);
    dashboards.remove(id);
    _prefs.remove('mapping:$id');
    if (currentDatasetId == id) {
      currentDataset = null;
      currentDatasetId = null;
      _prefs.remove('currentDatasetId');
    }
    notifyListeners();
  }

  // ───────── Column mapping (client-side; no backend endpoint) ─────────
  Map<String, String>? mappingFor(String datasetId) {
    final raw = _prefs.getString('mapping:$datasetId');
    if (raw == null) return null;
    return Map<String, String>.from(jsonDecode(raw));
  }

  void saveMapping(String datasetId, Map<String, String> mapping) {
    _prefs.setString('mapping:$datasetId', jsonEncode(mapping));
    dashboards.remove(datasetId);
    notifyListeners();
  }

  /// Status pill shown in "Recent analysis sessions".
  ({String label, String tone}) sessionStatus(Dataset d) {
    switch (d.status) {
      case 'Failed':
        return (label: 'File rejected', tone: 'error');
      case 'Uploaded':
      case 'Profiling':
        return (label: 'Profiling', tone: 'warn');
      case 'Cleaning':
        return (label: 'Cleaning', tone: 'warn');
      case 'Deleted':
        return (label: 'Deleted', tone: 'error');
    }
    if (mappingFor(d.id) == null) return (label: 'Mapping columns', tone: 'warn');
    return (label: 'Results available', tone: 'success');
  }

  // ───────── Dashboards (in-memory cache) ─────────
  final Map<String, DashboardData> dashboards = {};
  final Map<String, String> dashboardInsights = {};

  // ───────── Health ─────────
  bool? apiHealthy;
  bool? apiReady;

  Future<void> checkHealth() async {
    apiHealthy = await api.health();
    apiReady = await api.healthReady();
    notifyListeners();
  }

  // ───────── Preferences (local only) ─────────
  String get baseUrl => api.baseUrl;

  void setBaseUrl(String url) {
    var u = url.trim();
    if (u.endsWith('/')) u = u.substring(0, u.length - 1);
    api.baseUrl = u;
    _prefs.setString('baseUrl', u);
    notifyListeners();
    checkHealth();
  }

  ThemeMode get themeMode => switch (_prefs.getString('theme')) { 'light' => ThemeMode.light, 'system' => ThemeMode.system, _ => ThemeMode.dark };

  void setThemeMode(ThemeMode m) {
    _prefs.setString('theme', switch (m) { ThemeMode.light => 'light', ThemeMode.system => 'system', _ => 'dark' });
    notifyListeners();
  }

  String get currency => _prefs.getString('currency') ?? 'EGP';
  void setCurrency(String c) {
    _prefs.setString('currency', c);
    dashboards.clear();
    notifyListeners();
  }

  String get language => _prefs.getString('language') ?? 'English';
  void setLanguage(String l) {
    _prefs.setString('language', l);
    notifyListeners();
  }

  bool pref(String key, bool fallback) => _prefs.getBool('pref:$key') ?? fallback;
  void setPref(String key, bool v) {
    _prefs.setBool('pref:$key', v);
    notifyListeners();
  }

  String get retention => _prefs.getString('retention') ?? '30 days';
  void setRetention(String v) {
    _prefs.setString('retention', v);
    notifyListeners();
  }
}
