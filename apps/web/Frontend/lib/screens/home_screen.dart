import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/dataset_inspector.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/common.dart';
import '../widgets/shell.dart';
import 'home_mobile.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<AppState>().refreshWorkspace();
    });
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final firstName = (s.user?.displayName ?? 'there').split(' ').first;
    final analyzedCount = s.datasets.where((d) => d.status == 'Analyzed').length;
    final totalRows = s.datasets.fold<int>(0, (sum, d) => sum + (d.rowCount ?? 0));
    final activeExperiments = s.experiments.where((e) => e.isActive).length;
    final completedExperiments = s.experiments.where((e) => e.status == 'Completed').length;
    final failedDatasets = s.datasets.where((d) => d.status == 'Failed').toList();
    final awaitingApproval = s.experiments.where((e) => e.isWaitingApproval).toList();
    final failedExperiments = s.experiments.where((e) => e.status == 'Failed').toList();

    return AppShell(
      breadcrumb: 'Workspace',
      title: 'Overview',
      mobile: buildMobileHome(context),
      actions: [
        ZButton(
          label: 'Refresh',
          icon: Icons.refresh_rounded,
          style: ZButtonStyle.secondary,
          onPressed: s.refreshWorkspace,
        ),
        ZButton(
          label: 'Trained Models',
          icon: Icons.model_training_outlined,
          style: ZButtonStyle.outline,
          onPressed: () => s.go(AppRoute.models),
        ),
        ZButton(
          label: 'AutoML Studio',
          icon: Icons.science_outlined,
          onPressed: () => s.go(AppRoute.experiments),
        ),
      ],
      child: PageBody(children: [
        // Welcome banner
        ZCard(
          color: z.surface,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${greeting()}, $firstName', style: heading(24, color: z.text)),
                  const SizedBox(height: 6),
                  Text(
                    s.currentDataset != null
                        ? 'Active dataset: ${s.currentDataset!.name} (${fmtInt(s.currentDataset!.rowCount)} rows × ${fmtInt(s.currentDataset!.columnCount)} columns).'
                        : 'Select or upload any structured dataset to launch AutoML, inspect trained models, or explore KPIs.',
                    style: TextStyle(color: z.textMuted, fontSize: 14, height: 1.45),
                  ),
                ]),
              ),
              const SizedBox(width: 16),
              Wrap(spacing: 10, runSpacing: 10, children: [
                ZButton(
                  label: 'Upload dataset',
                  icon: Icons.cloud_upload_outlined,
                  style: ZButtonStyle.secondary,
                  onPressed: () => s.go(AppRoute.upload),
                ),
                if (s.currentDataset != null)
                  ZButton(
                    label: 'Open exploratory view',
                    icon: Icons.analytics_outlined,
                    style: ZButtonStyle.outline,
                    onPressed: () => s.go(AppRoute.dashboard),
                  ),
                ZButton(
                  label: 'Ask AI Copilot',
                  icon: Icons.auto_awesome_outlined,
                  style: ZButtonStyle.secondary,
                  onPressed: () => s.go(AppRoute.copilot),
                ),
              ]),
            ],
          ),
        ),

        // Attention & error banners based on real workspace state
        if (s.datasetsError != null) ErrorBanner(s.datasetsError!, onRetry: s.refreshWorkspace),
        if (s.apiHealthy == false)
          ErrorBanner('Backend API health check failed. Verify connectivity in Settings.', onRetry: s.checkHealth),
        if (failedDatasets.isNotEmpty)
          ErrorBanner(
            '${failedDatasets.length} dataset${failedDatasets.length == 1 ? '' : 's'} failed processing (latest: ${failedDatasets.first.name}).',
            onRetry: () => s.openDataset(failedDatasets.first.id, goTo: AppRoute.profile),
          ),
        if (awaitingApproval.isNotEmpty)
          ErrorBanner(
            '${awaitingApproval.length} AutoML experiment${awaitingApproval.length == 1 ? '' : 's'} awaiting execution-plan approval.',
            tone: Tone.info,
            onRetry: () => s.go(AppRoute.experiments),
          ),
        if (failedExperiments.isNotEmpty)
          ErrorBanner(
            '${failedExperiments.length} experiment${failedExperiments.length == 1 ? '' : 's'} failed — inspect logs or retry in Experiments.',
            tone: Tone.warn,
            onRetry: () => s.go(AppRoute.experiments),
          ),

        // Real workspace KPI strip (AutoML & Trained Models first)
        KpiGrid(children: [
          KpiTile(
            label: 'AUTOML EXPERIMENTS',
            value: fmtInt(s.experiments.length),
            caption: '$completedExperiments completed · $activeExperiments active',
          ),
          KpiTile(
            label: 'TRAINED MODELS',
            value: fmtInt(s.models.length),
            caption: s.models.isEmpty ? 'Train a model from Experiments' : 'Latest: ${s.models.first.algorithm}',
          ),
          KpiTile(
            label: 'DATASETS IN WORKSPACE',
            value: fmtInt(s.datasets.length),
            caption: s.datasets.isEmpty ? 'Upload CSV, Excel, Parquet, JSON' : '$analyzedCount analyzed · ${fmtCompact(totalRows)} rows',
          ),
          KpiTile(
            label: 'GENERATED REPORTS',
            value: fmtInt(s.reports.length),
            caption: s.reports.isEmpty ? 'HTML, PDF & JSON reports' : 'Ready for preview & export',
          ),
        ]),

        // Quick workflow actions (AutoML & Trained Models first)
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SectionHeader('Quick workflows', subtitle: 'Start with AutoML and trained models, or jump to any dataset stage'),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth >= 1080 ? 3 : (c.maxWidth >= 600 ? 2 : 1);
            final actions = [
              (
                icon: Icons.science_outlined,
                title: 'AutoML Studio',
                sub: 'Plan, train & evaluate models',
                onTap: () => s.go(AppRoute.experiments),
              ),
              (
                icon: Icons.model_training_outlined,
                title: 'Trained Models',
                sub: 'Compare scores & run inference',
                onTap: () => s.go(AppRoute.models),
              ),
              (
                icon: Icons.cloud_upload_outlined,
                title: 'Upload dataset',
                sub: 'CSV, XLSX — any domain',
                onTap: () => s.go(AppRoute.upload),
              ),
              (
                icon: Icons.cleaning_services_outlined,
                title: 'Profile & clean',
                sub: s.currentDataset?.name ?? 'Inspect schema & outliers',
                onTap: () => s.go(s.currentDataset != null ? AppRoute.profile : AppRoute.upload),
              ),
              (
                icon: Icons.insights_outlined,
                title: 'Exploratory Analysis',
                sub: 'Distributions, correlations, forecast',
                onTap: () => s.go(s.currentDataset != null ? AppRoute.dashboard : AppRoute.upload),
              ),
              (
                icon: Icons.auto_awesome_outlined,
                title: 'Ask AI Copilot',
                sub: 'Natural-language Q&A & code',
                onTap: () => s.go(AppRoute.copilot),
              ),
            ];
            return GridView.count(
              crossAxisCount: cols,
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 2.8,
              children: [
                for (final a in actions)
                  _QuickActionTile(icon: a.icon, title: a.title, subtitle: a.sub, onTap: a.onTap),
              ],
            );
          }),
        ]),

        // Two-column recent Experiments & Trained Models (primary focus)
        LayoutBuilder(builder: (context, c) {
          final expCard = _RecentExperimentsCard(experiments: s.experiments, onOpen: () => s.go(AppRoute.experiments));
          final modCard = _RecentModelsCard(models: s.models, onOpen: () => s.go(AppRoute.models));
          if (c.maxWidth < 900) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [expCard, const SizedBox(height: 16), modCard]);
          }
          return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: expCard),
            const SizedBox(width: 16),
            Expanded(child: modCard),
          ]);
        }),

        // Recent datasets table
        ZCard(
          padding: EdgeInsets.zero,
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              child: SectionHeader(
                'Recent datasets',
                subtitle: s.datasets.isEmpty ? 'No datasets uploaded yet' : '${s.datasets.length} datasets stored privately',
                trailing: ZLink('Upload or manage all', onTap: () => s.go(AppRoute.upload)),
              ),
            ),
            if (s.datasetsLoading && s.datasets.isEmpty)
              const LoadingBox(label: 'Loading workspace datasets...', height: 160)
            else if (s.datasets.isEmpty)
              EmptyState(
                icon: Icons.table_chart_outlined,
                title: 'Upload your first dataset',
                message: 'PipeMind accepts structured data from any field — finance, healthcare, science, engineering, retail, or operations.',
                action: ZButton(label: 'Upload dataset', icon: Icons.upload_file_outlined, onPressed: () => s.go(AppRoute.upload)),
              )
            else
              ZTable(
                minWidth: 680,
                columns: const ['Dataset', 'Rows', 'Columns', 'Quality', 'Status', 'Updated'],
                numericColumns: const {1, 2, 3},
                rows: [
                  for (final d in s.datasets.take(8))
                    [
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(d.name, overflow: TextOverflow.ellipsis, style: cellText(context, strong: true)),
                        if (stripModuleTag(d.description).isNotEmpty)
                          Text(stripModuleTag(d.description), overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 12)),
                      ]),
                      Text(fmtInt(d.rowCount), style: cellText(context)),
                      Text(fmtInt(d.columnCount), style: cellText(context)),
                      Text(d.qualityScore != null ? '${d.qualityScore!.toStringAsFixed(0)}%' : '—', style: cellText(context)),
                      Pill(s.sessionStatus(d).label, tone: toneFrom(s.sessionStatus(d).tone)),
                      Text(fmtRelative(d.lastActivity), style: TextStyle(color: z.textMuted, fontSize: 12.5)),
                    ],
                ],
                onRowTap: (i) => s.openDataset(s.datasets[i].id, goTo: AppRoute.profile),
              ),
          ]),
        ),

        // Platform capabilities discovered from GET /api/v1/capabilities
        if (s.capabilities != null && s.capabilities!.capabilities.isNotEmpty)
          ZCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SectionHeader(
                'Platform capabilities',
                subtitle: 'Live analytical engines discovered from backend services',
                size: 16,
                trailing: Tag(s.capabilities!.e2bConfigured ? 'Sandbox ready' : 'Local Python mode'),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final cap in s.capabilities!.capabilities)
                    Tooltip(
                      message: '${cap.description} (${cap.executionMode})',
                      child: Pill(
                        cap.name,
                        tone: cap.available ? Tone.success : Tone.neutral,
                      ),
                    ),
                ],
              ),
            ]),
          ),
      ]),
    );
  }
}

class _QuickActionTile extends StatelessWidget {
  const _QuickActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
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
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(ZRadii.md)),
              child: Icon(icon, size: 19, color: z.brand),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.textMuted, fontSize: 12)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _RecentExperimentsCard extends StatelessWidget {
  const _RecentExperimentsCard({required this.experiments, required this.onOpen});
  final List<MlExperiment> experiments;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('Recent experiments', size: 16, trailing: ZLink('Open AutoML', onTap: onOpen)),
        const SizedBox(height: 12),
        if (experiments.isEmpty)
          Text('No AutoML experiments run yet.', style: TextStyle(color: z.textMuted, fontSize: 13.5))
        else
          for (final e in experiments.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(e.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    Text(
                      '${e.taskType ?? 'AutoML'}${e.targetColumn != null ? ' · target: ${e.targetColumn}' : ''} · ${fmtRelative(e.createdAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: z.textMuted, fontSize: 12),
                    ),
                  ]),
                ),
                const SizedBox(width: 8),
                Pill(
                  e.status,
                  tone: e.status == 'Completed'
                      ? Tone.success
                      : (e.status == 'Failed' ? Tone.error : (e.isWaitingApproval ? Tone.info : Tone.warn)),
                ),
              ]),
            ),
      ]),
    );
  }
}

class _RecentModelsCard extends StatelessWidget {
  const _RecentModelsCard({required this.models, required this.onOpen});
  final List<MlModel> models;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('Trained models', size: 16, trailing: ZLink('Open registry', onTap: onOpen)),
        const SizedBox(height: 12),
        if (models.isEmpty)
          Text('Trained models from AutoML experiments will appear here.', style: TextStyle(color: z.textMuted, fontSize: 13.5))
        else
          for (final m in models.take(5))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(m.modelName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    Text(
                      '${m.algorithm} · ${m.primaryMetric ?? 'score'}: ${m.testScore?.toStringAsFixed(3) ?? m.validationScore?.toStringAsFixed(3) ?? '—'} · ${fmtRelative(m.createdAt)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: z.textMuted, fontSize: 12),
                    ),
                  ]),
                ),
                const SizedBox(width: 8),
                Tag(m.taskType ?? 'ML'),
              ]),
            ),
      ]),
    );
  }
}
