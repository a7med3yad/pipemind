import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../models/observability_models.dart';
import '../widgets/mobile.dart';
import '../widgets/observability_widgets.dart';
import '../widgets/shell.dart';

class InfrastructureMonitoringScreen extends StatefulWidget {
  const InfrastructureMonitoringScreen({super.key});

  @override
  State<InfrastructureMonitoringScreen> createState() => _InfrastructureMonitoringScreenState();
}

class _InfrastructureMonitoringScreenState extends State<InfrastructureMonitoringScreen> {
  static const _ranges = ['5m', '15m', '30m', '1h', '6h', '24h'];

  String _range = '15m';
  bool _autoRefresh = true;
  bool _loading = true;
  String? _error;
  InfrastructureMonitoringData? _data;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _load();
    _restartTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _restartTimer() {
    _timer?.cancel();
    if (_autoRefresh) {
      _timer = Timer.periodic(const Duration(seconds: 15), (_) {
        if (mounted && !_loading) _load(silent: true);
      });
    }
  }

  Future<void> _load({bool silent = false}) async {
    final s = context.read<AppState>();
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final res = await s.api.getInfrastructureMonitoring(range: _range);
      if (!mounted) return;
      setState(() {
        _data = res;
        _error = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final body = ObsCanvas(child: _buildBody(context));

    return AppShell(
      breadcrumb: 'Observability',
      title: 'Infrastructure Monitoring',
      mobile: MobileChrome(
        title: 'Infrastructure Monitoring',
        subtitle: _data?.prometheusStatus == 'connected' ? 'Prometheus connected' : 'Prometheus status',
        tabBar: true,
        actions: [
          MobileIconButton(icon: Icons.refresh_rounded, label: 'Refresh', onPressed: _loading ? null : () => _load()),
        ],
        body: body,
      ),
      child: body,
    );
  }

  Widget _buildBody(BuildContext context) {
    final d = _data;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _monitoringHeader(d),
        const SizedBox(height: 14),
        if (_loading && d == null)
          const ObsPanel(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: CircularProgressIndicator(strokeWidth: 2, color: ObsColors.blue),
              ),
            ),
          )
        else if (_error != null && d == null)
          ObsUnavailableNotice(
            title: 'Could not reach observability gateway',
            message: _error!,
            onRetry: _load,
          )
        else if (d != null) ...[
          if (!d.prometheusAvailable) ...[
            ObsUnavailableNotice(
              title: d.prometheusStatus == 'timeout'
                  ? 'Prometheus Query Timeout'
                  : 'Prometheus Server Unavailable',
              message: d.errorMessage ?? 'Prometheus is currently unreachable. Verify the monitoring profile and network connectivity.',
              onRetry: _load,
            ),
            const SizedBox(height: 14),
          ],
          _kpiGrid(d.kpis),
          const SizedBox(height: 16),
          _detailedSections(d),
          const SizedBox(height: 16),
          _targetHealthPanel(d.targetHealth),
          const SizedBox(height: 16),
          _alertsPanel(d.alerts),
        ],
      ],
    );
  }

  Widget _monitoringHeader(InfrastructureMonitoringData? d) {
    final statusLabel = switch (d?.prometheusStatus) {
      'connected' => 'Prometheus Connected',
      'timeout' => 'Query Timeout',
      'unavailable' => 'Prometheus Unavailable',
      _ => _loading ? 'Checking Prometheus...' : 'Unknown',
    };
    final statusKey = d?.prometheusStatus ?? (_loading ? 'pending' : 'unavailable');
    final updatedStr = d?.lastUpdatedUtc != null ? _fmtHms(d!.lastUpdatedUtc!) : '—';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: ObsColors.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: ObsColors.border),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Icon(Icons.dns_rounded, size: 17, color: ObsColors.blue),
              const Text(
                'Infrastructure Monitoring',
                style: TextStyle(color: ObsColors.text, fontSize: 14.5, fontWeight: FontWeight.w600),
              ),
              ObsStatusBadge(statusLabel, status: statusKey),
              Text(
                'Updated $updatedStr${d != null ? ' · ${d.queryDurationMs}ms' : ''}',
                style: obsMonoStyle.copyWith(fontSize: 11.5, color: ObsColors.textMuted),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                decoration: BoxDecoration(
                  color: ObsColors.bg,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: ObsColors.border),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final r in _ranges)
                      InkWell(
                        onTap: () {
                          if (_range == r) return;
                          setState(() => _range = r);
                          _load();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                          decoration: BoxDecoration(
                            color: _range == r ? ObsColors.blue.withValues(alpha: 0.22) : Colors.transparent,
                            border: _range == r ? Border.all(color: ObsColors.blue) : null,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            r,
                            style: obsMonoStyle.copyWith(
                              fontSize: 11.5,
                              fontWeight: _range == r ? FontWeight.w700 : FontWeight.w500,
                              color: _range == r ? ObsColors.infoFg : ObsColors.textMuted,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              InkWell(
                onTap: () {
                  setState(() => _autoRefresh = !_autoRefresh);
                  _restartTimer();
                },
                borderRadius: BorderRadius.circular(4),
                child: Container(
                  height: 30,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: _autoRefresh ? ObsColors.greenBg : ObsColors.surfaceAlt,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: _autoRefresh ? ObsColors.greenFg.withValues(alpha: 0.4) : ObsColors.border),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _autoRefresh ? Icons.sync_rounded : Icons.sync_disabled_rounded,
                        size: 14,
                        color: _autoRefresh ? ObsColors.greenFg : ObsColors.textMuted,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        _autoRefresh ? 'Auto 15s' : 'Auto Off',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: _autoRefresh ? ObsColors.greenFg : ObsColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ObsButton(
                label: 'Refresh',
                icon: Icons.refresh_rounded,
                compact: true,
                loading: _loading,
                onPressed: _loading ? null : () => _load(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kpiGrid(List<InfrastructureKpi> kpis) {
    return LayoutBuilder(
      builder: (context, c) {
        final cols = c.maxWidth >= 1120 ? 4 : (c.maxWidth >= 680 ? 2 : 1);
        final itemW = (c.maxWidth - 10 * (cols - 1)) / cols;
        return Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final k in kpis)
              SizedBox(width: itemW, child: ObsKpiTile(kpi: k)),
          ],
        );
      },
    );
  }

  Widget _detailedSections(InfrastructureMonitoringData d) {
    return LayoutBuilder(
      builder: (context, c) {
        final twoCol = c.maxWidth >= 980;
        final w = twoCol ? (c.maxWidth - 12) / 2 : c.maxWidth;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(width: w, child: _sectionPanel(d.cpu, unitSuffix: '%')),
                SizedBox(width: w, child: _sectionPanel(d.memory, unitSuffix: '')),
                SizedBox(width: w, child: _sectionPanel(d.storage, unitSuffix: '')),
                SizedBox(width: w, child: _sectionPanel(d.network, unitSuffix: '')),
              ],
            ),
            const SizedBox(height: 12),
            _applicationPanel(d.applicationAndContainers),
          ],
        );
      },
    );
  }

  Widget _sectionPanel(InfrastructureSection sec, {required String unitSuffix}) {
    final summaryEntries = sec.summary.entries.where((e) => e.value != null).toList();
    return ObsPanel(
      title: sec.title,
      trailing: ObsStatusBadge(sec.available ? 'Active' : 'Unavailable', status: sec.available ? 'healthy' : 'neutral'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (summaryEntries.isNotEmpty) ...[
            Wrap(
              spacing: 16,
              runSpacing: 6,
              children: [
                for (final e in summaryEntries)
                  _miniStat(_prettyKey(e.key), _fmtSummaryValue(e.key, e.value)),
              ],
            ),
            const SizedBox(height: 10),
          ],
          ObsTimeSeriesChart(
            series: sec.series,
            unitSuffix: unitSuffix,
            emptyMessage: sec.unavailableReason ?? 'No samples available for this section.',
          ),
        ],
      ),
    );
  }

  Widget _applicationPanel(InfrastructureSection app) {
    final sum = app.summary;
    final httpDist = sum['httpStatusDistribution'] is Map
        ? Map<String, dynamic>.from(sum['httpStatusDistribution'] as Map)
        : <String, dynamic>{};
    final uptimes = sum['uptimesSeconds'] is Map
        ? Map<String, dynamic>.from(sum['uptimesSeconds'] as Map)
        : <String, dynamic>{};
    final restarts = sum['restarts'] is Map
        ? Map<String, dynamic>.from(sum['restarts'] as Map)
        : <String, dynamic>{};

    return ObsPanel(
      title: 'Application & Containers',
      subtitle: 'API request rates, latency percentiles, HTTP status distribution, container restarts, and service uptime',
      trailing: ObsStatusBadge(app.available ? 'Active' : 'Unavailable', status: app.available ? 'healthy' : 'neutral'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 22,
            runSpacing: 10,
            children: [
              _miniStat('Request Rate', sum['requestRatePerSec'] != null ? '${fmtNum(sum['requestRatePerSec'] as num, decimals: 2)} req/s' : 'Unavailable'),
              _miniStat('5xx Error Rate', sum['errorRatePct'] != null ? '${fmtNum(sum['errorRatePct'] as num, decimals: 2)}%' : 'Unavailable'),
              _miniStat('Latency p50', sum['latencyP50Ms'] != null ? '${fmtNum(sum['latencyP50Ms'] as num, decimals: 1)} ms' : 'Unavailable'),
              _miniStat('Latency p95', sum['latencyP95Ms'] != null ? '${fmtNum(sum['latencyP95Ms'] as num, decimals: 1)} ms' : 'Unavailable'),
              _miniStat('Latency p99', sum['latencyP99Ms'] != null ? '${fmtNum(sum['latencyP99Ms'] as num, decimals: 1)} ms' : 'Unavailable'),
            ],
          ),
          const SizedBox(height: 12),
          ObsTimeSeriesChart(
            series: app.series,
            height: 185,
            emptyMessage: app.unavailableReason ?? 'No application HTTP or latency samples recorded yet.',
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            children: [
              _kvBox('HTTP Status Distribution', httpDist.isEmpty ? const {'Notice': 'No HTTP samples in window'} : httpDist),
              _kvBox('Process & Service Uptime', uptimes.isEmpty
                  ? const {'Notice': 'No process_start_time_seconds scraped'}
                  : uptimes.map((k, v) => MapEntry(k, _fmtUptime(v)))),
              _kvBox('Container Restart Counts', restarts.isEmpty ? const {'Notice': 'Requires cAdvisor / kube-state-metrics'} : restarts),
            ],
          ),
        ],
      ),
    );
  }

  Widget _kvBox(String title, Map<String, dynamic> entries) {
    return Container(
      constraints: const BoxConstraints(minWidth: 260, maxWidth: 420),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: ObsColors.surfaceAlt,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: ObsColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(color: ObsColors.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          for (final e in entries.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(child: Text(e.key, overflow: TextOverflow.ellipsis, style: obsMonoStyle.copyWith(fontSize: 11.5, color: ObsColors.textSecondary))),
                  const SizedBox(width: 10),
                  Text('${e.value}', style: obsMonoStyle.copyWith(fontSize: 11.5, color: ObsColors.text, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _targetHealthPanel(PrometheusTargetSummary summary) {
    return ObsPanel(
      title: 'Prometheus Scrape Target Health',
      subtitle: 'Prometheus Server: ${summary.prometheusServerAvailable ? 'Healthy' : 'Unavailable'} · Targets: ${summary.healthyTargets}/${summary.totalTargets} Up',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          ObsStatusBadge('Server ${summary.prometheusServerAvailable ? 'UP' : 'DOWN'}', status: summary.prometheusServerAvailable ? 'up' : 'down'),
          const SizedBox(width: 8),
          ObsStatusBadge(
            '${summary.healthyTargets}/${summary.totalTargets} Targets Up',
            status: summary.totalTargets == 0 ? 'neutral' : (summary.unhealthyTargets == 0 ? 'up' : 'warning'),
          ),
        ],
      ),
      child: summary.targets.isEmpty
          ? const Text('No active scrape targets reported by Prometheus.', style: TextStyle(color: ObsColors.textMuted, fontSize: 12))
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 34,
                dataRowMinHeight: 36,
                dataRowMaxHeight: 48,
                columnSpacing: 22,
                headingTextStyle: const TextStyle(color: ObsColors.textMuted, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.4),
                dataTextStyle: obsMonoStyle.copyWith(fontSize: 11.5),
                columns: const [
                  DataColumn(label: Text('JOB')),
                  DataColumn(label: Text('INSTANCE')),
                  DataColumn(label: Text('STATUS')),
                  DataColumn(label: Text('LAST SCRAPE')),
                  DataColumn(label: Text('DURATION')),
                  DataColumn(label: Text('LAST ERROR')),
                ],
                rows: [
                  for (final t in summary.targets)
                    DataRow(cells: [
                      DataCell(Text(t.job, style: const TextStyle(color: ObsColors.text, fontWeight: FontWeight.w600))),
                      DataCell(Text(t.instance)),
                      DataCell(ObsStatusBadge(t.health.toUpperCase(), status: t.health)),
                      DataCell(Text(t.lastScrapeUtc != null ? _fmtHms(t.lastScrapeUtc!) : '—')),
                      DataCell(Text('${(t.lastScrapeDurationSeconds * 1000).toStringAsFixed(1)} ms')),
                      DataCell(
                        SizedBox(
                          width: 280,
                          child: Text(
                            t.lastError ?? '—',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: t.lastError != null ? ObsColors.redFg : ObsColors.textFaint, fontSize: 11.5),
                          ),
                        ),
                      ),
                    ]),
                ],
              ),
            ),
    );
  }

  Widget _alertsPanel(AlertsSummary alerts) {
    return ObsPanel(
      title: 'Prometheus Alerts & Rules',
      subtitle: alerts.alertingConfigured
          ? '${alerts.alertRulesCount} rule(s) loaded · ${alerts.activeAlertsCount} active alert(s)'
          : 'Alerting integration status',
      trailing: ObsStatusBadge(
        alerts.alertingConfigured
            ? (alerts.activeAlertsCount > 0 ? '${alerts.activeAlertsCount} Firing' : '0 Firing')
            : 'Not Configured',
        status: !alerts.alertingConfigured ? 'neutral' : (alerts.activeAlertsCount > 0 ? 'firing' : 'healthy'),
      ),
      child: !alerts.alertingConfigured
          ? Row(
              children: [
                const Icon(Icons.notifications_off_outlined, size: 17, color: ObsColors.textFaint),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    alerts.notice ?? 'Prometheus alert rules and Alertmanager are not configured in this deployment.',
                    style: const TextStyle(color: ObsColors.textMuted, fontSize: 12.5),
                  ),
                ),
              ],
            )
          : (alerts.alerts.isEmpty
              ? const Text('All configured alert rules are inactive (no firing alerts).', style: TextStyle(color: ObsColors.greenFg, fontSize: 12.5))
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    headingRowHeight: 34,
                    dataRowMinHeight: 36,
                    dataRowMaxHeight: 54,
                    columnSpacing: 20,
                    headingTextStyle: const TextStyle(color: ObsColors.textMuted, fontSize: 11, fontWeight: FontWeight.w700),
                    columns: const [
                      DataColumn(label: Text('ALERT')),
                      DataColumn(label: Text('SEVERITY')),
                      DataColumn(label: Text('SERVICE')),
                      DataColumn(label: Text('STATE')),
                      DataColumn(label: Text('DURATION')),
                      DataColumn(label: Text('DESCRIPTION')),
                    ],
                    rows: [
                      for (final a in alerts.alerts)
                        DataRow(cells: [
                          DataCell(Text(a.name, style: const TextStyle(color: ObsColors.text, fontWeight: FontWeight.w600, fontSize: 12))),
                          DataCell(ObsStatusBadge(a.severity.toUpperCase(), status: a.severity == 'critical' ? 'critical' : 'warning')),
                          DataCell(Text(a.service, style: obsMonoStyle)),
                          DataCell(ObsStatusBadge(a.state.toUpperCase(), status: a.state)),
                          DataCell(Text(a.durationSeconds != null ? _fmtUptime(a.durationSeconds) : '—', style: obsMonoStyle)),
                          DataCell(SizedBox(width: 320, child: Text(a.description, overflow: TextOverflow.ellipsis, style: const TextStyle(color: ObsColors.textSecondary, fontSize: 12)))),
                        ]),
                    ],
                  ),
                )),
    );
  }

  Widget _miniStat(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: ObsColors.textFaint, fontSize: 10.5)),
        const SizedBox(height: 2),
        Text(value, style: obsNumStyle.copyWith(fontSize: 13)),
      ],
    );
  }

  static String _fmtHms(DateTime dt) {
    final l = dt.toLocal();
    return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}:${l.second.toString().padLeft(2, '0')}';
  }

  static String _prettyKey(String raw) => raw
      .replaceAllMapped(RegExp(r'([A-Z])'), (m) => ' ${m.group(1)}')
      .replaceFirstMapped(RegExp(r'^[a-z]'), (m) => m.group(0)!.toUpperCase());

  static String _fmtSummaryValue(String key, dynamic val) {
    if (val is num) {
      final k = key.toLowerCase();
      if (k.contains('bytespersec')) return '${fmtBytes(val.round())}/s';
      if (k.contains('bytes')) return fmtBytes(val.round());
      if (k.contains('pct')) return '${val.toStringAsFixed(1)}%';
      return fmtNum(val, decimals: 2);
    }
    return val?.toString() ?? '—';
  }

  static String _fmtUptime(dynamic secondsVal) {
    if (secondsVal is! num) return '—';
    final s = secondsVal.round();
    if (s < 60) return '${s}s';
    if (s < 3600) return '${s ~/ 60}m ${s % 60}s';
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    if (h < 24) return '${h}h ${m}m';
    return '${h ~/ 24}d ${h % 24}h';
  }
}
