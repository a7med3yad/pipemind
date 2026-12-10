import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../models/observability_models.dart';
import '../widgets/mobile.dart';
import '../widgets/observability_widgets.dart';
import '../widgets/shell.dart';

class ObservabilityOverviewScreen extends StatefulWidget {
  const ObservabilityOverviewScreen({super.key});

  @override
  State<ObservabilityOverviewScreen> createState() => _ObservabilityOverviewScreenState();
}

class _ObservabilityOverviewScreenState extends State<ObservabilityOverviewScreen> {
  bool _loading = true;
  String? _error;
  ObservabilityOverviewData? _data;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await s.api.getObservabilityOverview();
      if (!mounted) return;
      setState(() => _data = res);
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
      title: 'Overview',
      mobile: MobileChrome(
        title: 'Observability',
        subtitle: 'System & ML execution overview',
        tabBar: true,
        actions: [
          MobileIconButton(icon: Icons.refresh_rounded, label: 'Refresh', onPressed: _loading ? null : _load),
        ],
        body: body,
      ),
      child: body,
    );
  }

  Widget _buildBody(BuildContext context) {
    final s = context.read<AppState>();
    final d = _data;

    if (_loading && d == null) {
      return const ObsPanel(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 48),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2, color: ObsColors.blue)),
        ),
      );
    }
    if (_error != null && d == null) {
      return ObsUnavailableNotice(title: 'Could not load observability overview', message: _error!, onRetry: _load);
    }
    if (d == null) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: ObsColors.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: ObsColors.border),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Icon(Icons.monitor_heart_rounded, size: 17, color: ObsColors.blue),
                  const Text('Observability Overview', style: TextStyle(color: ObsColors.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
                  ObsStatusBadge(
                    d.overallInfrastructureStatus == 'healthy'
                        ? 'Infrastructure Healthy'
                        : (d.overallInfrastructureStatus == 'prometheus_unavailable' ? 'Prometheus Unavailable' : 'Degraded'),
                    status: d.overallInfrastructureStatus == 'healthy'
                        ? 'healthy'
                        : (d.overallInfrastructureStatus == 'prometheus_unavailable' ? 'unavailable' : 'degraded'),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ObsButton(label: 'Infrastructure', icon: Icons.dns_outlined, compact: true, onPressed: () => s.go(AppRoute.infrastructureMonitoring)),
                  ObsButton(label: 'ML Reports', icon: Icons.assignment_outlined, compact: true, onPressed: () => s.go(AppRoute.mlReports)),
                  ObsButton(label: 'Service Health', icon: Icons.health_and_safety_outlined, compact: true, onPressed: () => s.go(AppRoute.serviceHealth)),
                  ObsButton(label: 'Refresh', icon: Icons.refresh_rounded, compact: true, loading: _loading, onPressed: _loading ? null : _load),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Summary KPI Strip
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 960 ? 4 : (c.maxWidth >= 600 ? 2 : 1);
            final w = (c.maxWidth - 10 * (cols - 1)) / cols;
            return Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                SizedBox(
                  width: w,
                  child: _overviewStat(
                    'PROMETHEUS HEALTH',
                    d.prometheusHealthy ? 'Connected' : 'Unavailable',
                    '${d.healthyTargets}/${d.totalTargets} scrape targets up',
                    d.prometheusHealthy ? 'healthy' : 'unavailable',
                    () => s.go(AppRoute.infrastructureMonitoring),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: _overviewStat(
                    'ML SERVICES',
                    '${d.services.where((sv) => sv.status == 'healthy').length}/${d.services.length} Healthy',
                    'Platform & inference services',
                    d.services.any((sv) => sv.status == 'unavailable') ? 'degraded' : 'healthy',
                    () => s.go(AppRoute.serviceHealth),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: _overviewStat(
                    'ACTIVE ALERTS',
                    d.alertingConfigured ? '${d.activeAlertsCount}' : 'Not Configured',
                    d.alertingConfigured ? 'From Prometheus rules' : 'No alert rules loaded',
                    !d.alertingConfigured ? 'neutral' : (d.activeAlertsCount > 0 ? 'firing' : 'healthy'),
                    () => s.go(AppRoute.infrastructureMonitoring),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: _overviewStat(
                    'FAILED EXECUTIONS',
                    '${d.failedExecutions.length}',
                    'Recent AutoML & Chatbot runs',
                    d.failedExecutions.isEmpty ? 'healthy' : 'warning',
                    () => s.go(AppRoute.mlReports),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),

        // Service availability + Active Alerts
        LayoutBuilder(
          builder: (context, c) {
            final twoCol = c.maxWidth >= 960;
            final w = twoCol ? (c.maxWidth - 12) / 2 : c.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: w,
                  child: ObsPanel(
                    title: 'ML & Platform Service Availability',
                    trailing: ObsButton(label: 'Details', compact: true, onPressed: () => s.go(AppRoute.serviceHealth)),
                    child: Column(
                      children: [
                        for (final sv in d.services)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(sv.name, style: const TextStyle(color: ObsColors.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                      Text(sv.summary, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: ObsColors.textMuted, fontSize: 11.5)),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                ObsStatusBadge(sv.status.toUpperCase(), status: sv.status),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: ObsPanel(
                    title: 'Active Alerts & Failed Executions',
                    trailing: ObsStatusBadge(
                      '${d.activeAlerts.length} alerts · ${d.failedExecutions.length} failed',
                      status: (d.activeAlerts.isEmpty && d.failedExecutions.isEmpty) ? 'healthy' : 'warning',
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (!d.alertingConfigured)
                          const Text('Prometheus alerting rules are not configured.', style: TextStyle(color: ObsColors.textFaint, fontSize: 12))
                        else if (d.activeAlerts.isEmpty)
                          const Text('No active Prometheus alerts firing.', style: TextStyle(color: ObsColors.greenFg, fontSize: 12))
                        else
                          for (final a in d.activeAlerts)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  ObsStatusBadge(a.severity.toUpperCase(), status: a.severity),
                                  const SizedBox(width: 8),
                                  Expanded(child: Text('${a.name} (${a.service})', style: const TextStyle(color: ObsColors.text, fontSize: 12))),
                                ],
                              ),
                            ),
                        const Divider(color: ObsColors.border, height: 18),
                        const Text('FAILED EXECUTIONS', style: TextStyle(color: ObsColors.textMuted, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.4)),
                        const SizedBox(height: 6),
                        if (d.failedExecutions.isEmpty)
                          const Text('No recent failed ML executions.', style: TextStyle(color: ObsColors.textFaint, fontSize: 12))
                        else
                          for (final f in d.failedExecutions.take(5))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(
                                children: [
                                  ObsStatusBadge(f.serviceType, status: 'failed'),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${f.name}: ${f.errorMessage ?? 'Failed'}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: ObsColors.textSecondary, fontSize: 12),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),

        // Recent Executions & Recent ML Reports
        LayoutBuilder(
          builder: (context, c) {
            final twoCol = c.maxWidth >= 960;
            final w = twoCol ? (c.maxWidth - 12) / 2 : c.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: w,
                  child: ObsPanel(
                    title: 'Recent ML Executions',
                    child: d.recentExecutions.isEmpty
                        ? const Text('No recent ML executions recorded.', style: TextStyle(color: ObsColors.textFaint, fontSize: 12))
                        : Column(
                            children: [
                              for (final ex in d.recentExecutions)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 5),
                                  child: Row(
                                    children: [
                                      ObsStatusBadge(ex.serviceType, status: 'info'),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(ex.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: ObsColors.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                            Text(
                                              'Trace: ${ex.langfuseTraceId ?? 'None'} · ${fmtRelative(ex.startedAt)}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: obsMonoStyle.copyWith(fontSize: 11, color: ObsColors.textFaint),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      ObsStatusBadge(ex.status, status: ex.status),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                  ),
                ),
                SizedBox(
                  width: w,
                  child: ObsPanel(
                    title: 'Recent ML Execution Reports',
                    trailing: ObsButton(label: 'Open Report Center', compact: true, onPressed: () => s.go(AppRoute.mlReports)),
                    child: d.recentReports.isEmpty
                        ? const Text('No ML execution reports generated yet.', style: TextStyle(color: ObsColors.textFaint, fontSize: 12))
                        : Column(
                            children: [
                              for (final r in d.recentReports)
                                InkWell(
                                  onTap: () => s.openMlReports(reportId: r.id),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    child: Row(
                                      children: [
                                        ObsStatusBadge(r.serviceType, status: 'info'),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              Text(r.reportName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: ObsColors.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                                              Text(
                                                '${fmtRelative(r.generatedAt ?? r.createdAt)} · Trace ${r.langfuseTraceStatus ?? 'n/a'}',
                                                style: const TextStyle(color: ObsColors.textFaint, fontSize: 11),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        ObsStatusBadge(r.status, status: r.status),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _overviewStat(String label, String value, String sub, String status, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: ObsColors.surface,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: ObsColors.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(label, style: const TextStyle(color: ObsColors.textMuted, fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.45)),
                ObsStatusBadge(status.toUpperCase(), status: status),
              ],
            ),
            const SizedBox(height: 8),
            Text(value, style: obsNumStyle.copyWith(fontSize: 18)),
            const SizedBox(height: 3),
            Text(sub, style: const TextStyle(color: ObsColors.textFaint, fontSize: 11.5)),
          ],
        ),
      ),
    );
  }
}
