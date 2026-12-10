import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../models/observability_models.dart';
import '../widgets/mobile.dart';
import '../widgets/observability_widgets.dart';
import '../widgets/shell.dart';

class ServiceHealthScreen extends StatefulWidget {
  const ServiceHealthScreen({super.key});

  @override
  State<ServiceHealthScreen> createState() => _ServiceHealthScreenState();
}

class _ServiceHealthScreenState extends State<ServiceHealthScreen> {
  bool _loading = true;
  String? _error;
  ServiceHealthData? _data;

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
      final res = await s.api.getServiceHealth();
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
    final body = ObsCanvas(child: _buildBody());
    return AppShell(
      breadcrumb: 'Observability',
      title: 'Service Health',
      mobile: MobileChrome(
        title: 'Service Health',
        subtitle: _data != null ? 'Overall: ${_data!.overallStatus}' : null,
        tabBar: true,
        actions: [
          MobileIconButton(icon: Icons.refresh_rounded, label: 'Refresh', onPressed: _loading ? null : _load),
        ],
        body: body,
      ),
      child: body,
    );
  }

  Widget _buildBody() {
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
      return ObsUnavailableNotice(title: 'Failed to load service health', message: _error!, onRetry: _load);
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
          child: Row(
            children: [
              const Icon(Icons.health_and_safety_rounded, size: 17, color: ObsColors.blue),
              const SizedBox(width: 10),
              const Text('ML & Platform Service Health', style: TextStyle(color: ObsColors.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
              const SizedBox(width: 10),
              ObsStatusBadge(d.overallStatus.toUpperCase(), status: d.overallStatus),
              const Spacer(),
              if (d.checkedAtUtc != null)
                Padding(
                  padding: const EdgeInsets.only(right: 10),
                  child: Text('Checked ${fmtRelative(d.checkedAtUtc)}', style: obsMonoStyle.copyWith(fontSize: 11.5, color: ObsColors.textMuted)),
                ),
              ObsButton(label: 'Refresh', icon: Icons.refresh_rounded, compact: true, loading: _loading, onPressed: _loading ? null : _load),
            ],
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, c) {
            final cols = c.maxWidth >= 1040 ? 2 : 1;
            final w = cols == 2 ? (c.maxWidth - 12) / 2 : c.maxWidth;
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final sv in d.services)
                  SizedBox(width: w, child: _serviceCard(sv)),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _serviceCard(ServiceHealthItem sv) {
    return ObsPanel(
      title: sv.name,
      subtitle: sv.category,
      trailing: ObsStatusBadge(sv.status.toUpperCase(), status: sv.status),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(sv.summary, style: const TextStyle(color: ObsColors.textSecondary, fontSize: 12.5)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 20,
            runSpacing: 8,
            children: [
              if (sv.latencyMs != null) _metric('Avg Latency', '${sv.latencyMs!.toStringAsFixed(1)} ms'),
              if (sv.errorRatePct != null) _metric('Error Rate (24h)', '${sv.errorRatePct!.toStringAsFixed(1)}%'),
              if (sv.totalExecutions24h != null) _metric('Executions (24h)', '${sv.totalExecutions24h}'),
              if (sv.failedExecutions24h != null) _metric('Failed (24h)', '${sv.failedExecutions24h}'),
              for (final e in sv.details.entries)
                if (e.value != null) _metric(e.key, '${e.value}'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _metric(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(color: ObsColors.textFaint, fontSize: 10.5)),
        const SizedBox(height: 2),
        Text(value, style: obsMonoStyle.copyWith(fontSize: 12, color: ObsColors.text, fontWeight: FontWeight.w600)),
      ],
    );
  }
}
