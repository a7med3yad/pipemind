import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/dataset_inspector.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';

/// Responsive mobile Workspace Overview (< 700px viewport).
/// Displays real datasets, experiments, models, and quick actions without domain silos.
MobileChrome buildMobileHome(BuildContext context) {
  final z = context.z;
  final s = context.watch<AppState>();
  final firstName = (s.user?.displayName ?? 'there').split(' ').first;
  final failedDatasets = s.datasets.where((d) => d.status == 'Failed').toList();
  final awaitingExp = s.experiments.where((e) => e.isWaitingApproval).toList();
  final analyzedCount = s.datasets.where((d) => d.status == 'Analyzed').length;

  return MobileChrome(
    title: 'Overview',
    subtitle: '${greeting()}, $firstName',
    tabBar: true,
    actions: [
      IconButton(
        tooltip: 'Upload dataset',
        icon: Icon(Icons.upload_file_outlined, color: z.text),
        onPressed: () => s.go(AppRoute.upload),
      ),
      IconButton(
        tooltip: 'Refresh workspace',
        icon: Icon(Icons.refresh_rounded, color: z.text),
        onPressed: s.refreshWorkspace,
      ),
    ],
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (s.datasetsError != null) ...[
          ErrorBanner(s.datasetsError!, onRetry: s.refreshWorkspace),
          const SizedBox(height: 12),
        ],
        if (failedDatasets.isNotEmpty) ...[
          ErrorBanner(
            '${failedDatasets.length} dataset${failedDatasets.length == 1 ? '' : 's'} failed profiling.',
            onRetry: () => s.openDataset(failedDatasets.first.id, goTo: AppRoute.profile),
          ),
          const SizedBox(height: 12),
        ],
        if (awaitingExp.isNotEmpty) ...[
          ErrorBanner(
            '${awaitingExp.length} AutoML experiment${awaitingExp.length == 1 ? '' : 's'} awaiting plan approval.',
            tone: Tone.info,
            onRetry: () => s.go(AppRoute.experiments),
          ),
          const SizedBox(height: 12),
        ],

        // Compact 2x2 real workspace summary (AutoML & Models first)
        Row(children: [
          Expanded(
            child: _StatMiniCard(
              label: 'AutoML',
              value: fmtInt(s.experiments.length),
              caption: '${s.experiments.where((e) => e.isActive).length} active',
              icon: Icons.science_outlined,
              onTap: () => s.go(AppRoute.experiments),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _StatMiniCard(
              label: 'Trained Models',
              value: fmtInt(s.models.length),
              caption: s.models.isEmpty ? 'None trained yet' : 'Ready to predict',
              icon: Icons.model_training_outlined,
              onTap: () => s.go(AppRoute.models),
            ),
          ),
        ]),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(
            child: _StatMiniCard(
              label: 'Datasets',
              value: fmtInt(s.datasets.length),
              caption: '$analyzedCount analyzed',
              icon: Icons.storage_outlined,
              onTap: () => s.go(AppRoute.upload),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _StatMiniCard(
              label: 'Reports',
              value: fmtInt(s.reports.length),
              caption: s.reports.isEmpty ? 'Generate any time' : 'Available to view',
              icon: Icons.description_outlined,
              onTap: () => s.go(AppRoute.reports),
            ),
          ),
        ]),
        const SizedBox(height: 18),

        // Quick actions (AutoML & Trained Models first)
        SectionHeader('Quick actions', size: 16),
        const SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ZButton(
            label: 'AutoML Studio',
            icon: Icons.science_outlined,
            onPressed: () => s.go(AppRoute.experiments),
          ),
          ZButton(
            label: 'Trained Models',
            icon: Icons.model_training_outlined,
            style: ZButtonStyle.outline,
            onPressed: () => s.go(AppRoute.models),
          ),
          ZButton(
            label: 'Upload dataset',
            icon: Icons.cloud_upload_outlined,
            style: ZButtonStyle.secondary,
            onPressed: () => s.go(AppRoute.upload),
          ),
          ZButton(
            label: 'Explore analysis',
            icon: Icons.analytics_outlined,
            style: ZButtonStyle.secondary,
            onPressed: () => s.go(s.currentDataset != null ? AppRoute.dashboard : AppRoute.upload),
          ),
          ZButton(
            label: 'Ask Copilot',
            icon: Icons.auto_awesome_outlined,
            style: ZButtonStyle.secondary,
            onPressed: () => s.go(AppRoute.copilot),
          ),
        ]),
        const SizedBox(height: 20),

        // Datasets list
        SectionHeader(
          'Recent datasets',
          subtitle: s.datasets.isEmpty ? 'Upload CSV, Excel, Parquet, or JSON' : '${s.datasets.length} in workspace',
          size: 16,
          trailing: ZLink('Manage', onTap: () => s.go(AppRoute.upload)),
        ),
        const SizedBox(height: 10),
        if (s.datasetsLoading && s.datasets.isEmpty)
          const LoadingBox(label: 'Loading workspace...', height: 140)
        else if (s.datasets.isEmpty)
          EmptyState(
            icon: Icons.folder_open_outlined,
            title: 'No datasets yet',
            message: 'Upload structured data from any domain to profile columns, detect quality issues, and launch AutoML.',
            action: ZButton(label: 'Upload dataset', icon: Icons.upload_file_outlined, onPressed: () => s.go(AppRoute.upload)),
          )
        else
          for (final d in s.datasets.take(6)) ...[
            _MobileDatasetCard(
              dataset: d,
              status: s.sessionStatus(d),
              onTap: () => s.openDataset(d.id, goTo: AppRoute.profile),
            ),
            const SizedBox(height: 8),
          ],

        if (s.experiments.isNotEmpty) ...[
          const SizedBox(height: 12),
          SectionHeader(
            'Recent experiments',
            size: 16,
            trailing: ZLink('View all', onTap: () => s.go(AppRoute.experiments)),
          ),
          const SizedBox(height: 10),
          for (final exp in s.experiments.take(3)) ...[
            ZCard(
              padding: const EdgeInsets.all(14),
              child: InkWell(
                onTap: () => s.go(AppRoute.experiments),
                child: Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(exp.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontWeight: FontWeight.w600, fontSize: 14)),
                      const SizedBox(height: 3),
                      Text(
                        '${exp.taskType ?? 'AutoML'}${exp.targetColumn != null ? ' · ${exp.targetColumn}' : ''} · ${fmtRelative(exp.createdAt)}',
                        style: TextStyle(color: z.textMuted, fontSize: 12.5),
                      ),
                    ]),
                  ),
                  const SizedBox(width: 8),
                  Pill(
                    exp.status,
                    tone: exp.status == 'Completed'
                        ? Tone.success
                        : (exp.status == 'Failed' ? Tone.error : (exp.isWaitingApproval ? Tone.info : Tone.warn)),
                  ),
                ]),
              ),
            ),
            const SizedBox(height: 8),
          ],
        ],
      ],
    ),
  );
}

class _StatMiniCard extends StatelessWidget {
  const _StatMiniCard({
    required this.label,
    required this.value,
    required this.caption,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final String value;
  final String caption;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Material(
      color: z.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(ZRadii.lg), side: BorderSide(color: z.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(icon, size: 17, color: z.brand),
              const SizedBox(width: 6),
              Expanded(child: Text(label, style: TextStyle(color: z.textMuted, fontSize: 12.5, fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 8),
            Text(value, style: heading(22, color: z.text)),
            const SizedBox(height: 2),
            Text(caption, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }
}

class _MobileDatasetCard extends StatelessWidget {
  const _MobileDatasetCard({required this.dataset, required this.status, required this.onTap});
  final Dataset dataset;
  final ({String label, String tone}) status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final desc = stripModuleTag(dataset.description);
    return Material(
      color: z.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(ZRadii.lg), side: BorderSide(color: z.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(dataset.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text(
                  '${fmtInt(dataset.rowCount)} rows × ${fmtInt(dataset.columnCount)} cols${desc.isEmpty ? '' : ' · $desc'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: z.textMuted, fontSize: 12.5),
                ),
              ]),
            ),
            const SizedBox(width: 10),
            Pill(status.label, tone: toneFrom(status.tone)),
          ]),
        ),
      ),
    );
  }
}
