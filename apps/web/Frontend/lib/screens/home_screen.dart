import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';
import 'home_mobile.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    return AppShell(
      breadcrumb: 'Home',
      title: '${greeting()}, ${s.user?.firstName ?? ''}',
      actions: [
        ZButton(label: 'New AutoML run', icon: Icons.science_outlined, style: ZButtonStyle.outline, onPressed: () => s.go(AppRoute.experiments)),
        ZButton(label: 'Upload dataset', icon: Icons.upload_rounded, onPressed: () => s.go(AppRoute.upload)),
      ],
      mobile: const MobileChrome(header: MobileHomeHeader(), body: MobileHome(), tabBar: true),
      child: PageBody(gap: 24, children: [
        const _WorkspaceOverview(),
        const _QuickActions(),
        const _HowItWorks(),
        LayoutBuilder(builder: (context, c) {
          final wide = c.maxWidth >= 900;
          const recent = _RecentSessions();
          const copilot = RedChrome(child: _CopilotPromo());
          if (!wide) return const Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [recent, SizedBox(height: 20), copilot]);
          return const Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 2, child: recent), SizedBox(width: 20), Expanded(child: copilot)]);
        }),
      ]),
    );
  }
}

class _WorkspaceOverview extends StatelessWidget {
  const _WorkspaceOverview();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = context.watch<AppState>();
    final active = s.currentDataset;
    final readyCount = s.datasets.where((d) => d.status == 'Ready' || d.status == 'Analyzed').length;
    return ZCard(
      padding: const EdgeInsets.all(24),
      child: Wrap(
        spacing: 20,
        runSpacing: 16,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Generic AutoML & Tabular Intelligence', style: TextStyle(color: z.link, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.7)),
              const SizedBox(height: 6),
              Text('Build models and explore any dataset', style: heading(22, color: z.text)),
              const SizedBox(height: 6),
              Text(
                'Upload any CSV or Excel dataset — PipeMind automatically profiles your schema, runs AutoML experiments, manages trained models, and builds interactive dashboards.',
                style: TextStyle(color: z.textSecondary, fontSize: 14, height: 1.5),
              ),
            ]),
          ),
          Wrap(spacing: 12, runSpacing: 10, children: [
            _MiniStat(label: 'Datasets', value: fmtInt(s.datasets.length)),
            _MiniStat(label: 'Ready', value: fmtInt(readyCount)),
            if (active != null) _MiniStat(label: 'Active', value: active.originalFileName),
          ]),
        ],
      ),
    );
  }
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    return Container(
      constraints: const BoxConstraints(minWidth: 104, maxWidth: 200),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: z.surface2,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: z.border),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: TextStyle(color: z.textMuted, fontSize: 11.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 3),
        Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: heading(16, color: z.text)),
      ]),
    );
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = context.read<AppState>();
    final items = [
      (
        icon: Icons.science_outlined,
        title: 'AutoML Experiments',
        badge: 'PRIMARY',
        description: 'Plan, train, evaluate, and validate end-to-end ML pipelines on any dataset.',
        cta: 'Open AutoML →',
        route: AppRoute.experiments,
        primary: true,
      ),
      (
        icon: Icons.model_training_outlined,
        title: 'Trained Models',
        badge: 'REGISTRY',
        description: 'Compare validation scores, inspect metrics, and export trained pipelines.',
        cta: 'View Models →',
        route: AppRoute.models,
        primary: false,
      ),
      (
        icon: Icons.upload_file_outlined,
        title: 'Upload & Profile',
        badge: 'DATA',
        description: 'Upload any CSV or Excel file for automatic schema and quality checks.',
        cta: 'Upload Dataset →',
        route: AppRoute.upload,
        primary: false,
      ),
      (
        icon: Icons.dashboard_outlined,
        title: 'Analytics Dashboard',
        badge: 'INSIGHTS',
        description: 'Explore auto-detected KPIs, trends, distributions, and correlations.',
        cta: 'Open Dashboard →',
        route: AppRoute.dashboard,
        primary: false,
      ),
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Quick launch', subtitle: 'Start with AutoML and trained models, or jump straight into data profiling and dashboards.', size: 18),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 1120 ? 4 : (c.maxWidth >= 640 ? 2 : 1);
        final w = (c.maxWidth - (cols - 1) * 16) / cols;
        return Wrap(spacing: 16, runSpacing: 16, children: [
          for (final item in items)
            SizedBox(
              width: w,
              child: ZCard(
                padding: const EdgeInsets.all(20),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(11)),
                      child: Icon(item.icon, color: z.link, size: 21),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: z.chip, borderRadius: BorderRadius.circular(6)),
                      child: Text(item.badge, style: TextStyle(color: z.link, fontSize: 10, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
                    ),
                  ]),
                  const SizedBox(height: 14),
                  Text(item.title, style: heading(17, color: z.text)),
                  const SizedBox(height: 6),
                  Text(item.description, style: TextStyle(color: z.textMuted, fontSize: 13.5, height: 1.45)),
                  const SizedBox(height: 16),
                  ZButton(
                    label: item.cta,
                    style: item.primary ? ZButtonStyle.primary : ZButtonStyle.secondary,
                    height: 38,
                    expand: true,
                    onPressed: () => s.go(item.route),
                  ),
                ]),
              ),
            ),
        ]);
      }),
    ]);
  }
}

class _HowItWorks extends StatelessWidget {
  const _HowItWorks();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    const steps = [
      ('Upload any dataset', 'Drop a CSV or Excel file — any domain or schema.'),
      ('Automatic profiling', 'Missing values, duplicates and column types are checked.'),
      ('AutoML & Dashboard', 'Run AutoML experiments or view instant KPIs & charts.'),
      ('Copilot & Reports', 'Ask grounded questions and export clean reports.'),
    ];
    return ZCard(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      child: LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 860 ? 4 : 2;
        final w = (c.maxWidth - (cols - 1) * 24) / cols;
        return Wrap(spacing: 24, runSpacing: 16, children: [
          for (var i = 0; i < steps.length; i++)
            SizedBox(
              width: w,
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(
                  width: 28,
                  height: 28,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(8)),
                  child: Text('${i + 1}', style: TextStyle(color: z.link, fontSize: 13, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(steps[i].$1, style: TextStyle(color: z.text, fontSize: 14, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(steps[i].$2, style: TextStyle(color: z.textMuted, fontSize: 13, height: 1.4)),
                  ]),
                ),
              ]),
            ),
        ]);
      }),
    );
  }
}

class _RecentSessions extends StatelessWidget {
  const _RecentSessions();

  void _open(BuildContext context, AppState s, Dataset d) async {
    final status = s.sessionStatus(d).label;
    final route = switch (status) {
      'File rejected' => AppRoute.profile,
      'Profiling' || 'Cleaning' => AppRoute.profile,
      _ => AppRoute.dashboard,
    };
    try {
      await s.openDataset(d.id);
      s.go(route);
    } catch (e) {
      if (context.mounted) toast(context, e.toString(), error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final q = s.searchQuery.trim().toLowerCase();
    final rows = s.datasets
        .where((d) => q.isEmpty || d.originalFileName.toLowerCase().contains(q) || d.name.toLowerCase().contains(q))
        .take(q.isEmpty ? 8 : 50)
        .toList();

    Widget body;
    if (s.datasetsLoading && s.datasets.isEmpty) {
      body = const LoadingBox(height: 180);
    } else if (s.datasetsError != null && s.datasets.isEmpty) {
      body = Padding(padding: const EdgeInsets.all(20), child: ErrorBanner(s.datasetsError!, onRetry: s.refreshDatasets));
    } else if (rows.isEmpty) {
      body = EmptyState(
        icon: Icons.folder_open_outlined,
        title: q.isEmpty ? 'No datasets yet' : 'No matches',
        message: q.isEmpty ? 'Upload any CSV or Excel file to start analyzing or training models.' : 'No dataset matches “${s.searchQuery}”.',
      );
    } else {
      body = ZTable(
        minWidth: 600,
        columns: const ['Dataset', 'Rows', 'Status', 'Updated', ''],
        rows: [
          for (final d in rows)
            [
              Text(d.originalFileName, overflow: TextOverflow.ellipsis, style: cellText(context, strong: true)),
              Text(fmtInt(d.rowCount), style: cellText(context)),
              Pill(s.sessionStatus(d).label, tone: toneFrom(s.sessionStatus(d).tone)),
              Text(fmtRelative(d.lastActivity), style: cellText(context, color: z.textMuted, size: 13)),
              Align(alignment: Alignment.centerRight, child: ZLink('Open', onTap: () => _open(context, s, d))),
            ],
        ],
        onRowTap: (i) => _open(context, s, rows[i]),
      );
    }

    return ZCard(
      padding: EdgeInsets.zero,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: SectionHeader(
            q.isEmpty ? 'Recent datasets' : 'Search results',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (s.datasetsLoading) const Padding(padding: EdgeInsets.only(right: 12), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
              IconButton(tooltip: 'Refresh', onPressed: s.refreshDatasets, icon: Icon(Icons.refresh_rounded, size: 18, color: z.textMuted)),
              ZLink('View all', onTap: () => _showAll(context, s)),
            ]),
          ),
        ),
        body,
      ]),
    );
  }

  void _showAll(BuildContext context, AppState s) {
    final z = context.z;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860, maxHeight: 640),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(padding: const EdgeInsets.all(20), child: SectionHeader('All datasets (${s.datasets.length})', trailing: IconButton(onPressed: () => Navigator.pop(ctx), icon: Icon(Icons.close, color: z.textMuted)))),
            Expanded(
              child: SingleChildScrollView(
                child: ZTable(
                  columns: const ['Dataset', 'Rows', 'Columns', 'Status', 'Created'],
                  rows: [
                    for (final d in s.datasets)
                      [
                        Text(d.originalFileName, overflow: TextOverflow.ellipsis, style: cellText(ctx, strong: true)),
                        Text(fmtInt(d.rowCount), style: cellText(ctx)),
                        Text(fmtInt(d.columnCount), style: cellText(ctx)),
                        Pill(s.sessionStatus(d).label, tone: toneFrom(s.sessionStatus(d).tone)),
                        Text(fmtDate(d.createdAt), style: cellText(ctx, color: z.textMuted, size: 13)),
                      ],
                  ],
                  onRowTap: (i) {
                    Navigator.pop(ctx);
                    _open(context, s, s.datasets[i]);
                  },
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CopilotPromo extends StatelessWidget {
  const _CopilotPromo();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = context.read<AppState>();
    const question = 'Summarize the key patterns and metrics in this dataset';
    return ZCard(
      color: z.hero,
      padding: const EdgeInsets.all(22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: z.heroIconBg, borderRadius: BorderRadius.circular(10)),
            child: Icon(Icons.auto_awesome, color: z.heroIconFg, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text('AI Copilot — built in', style: heading(18, color: z.heroText))),
        ]),
        const SizedBox(height: 14),
        Text(
          'Ask about your results in plain language. Every number the Copilot quotes comes from the analytics engine — it never invents figures.',
          style: TextStyle(color: z.heroTextMuted, fontSize: 14, height: 1.55),
        ),
        const SizedBox(height: 14),
        Material(
          color: z.heroSoft,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => s.askCopilot(question),
            child: Container(
              height: 44,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.centerLeft,
              child: Row(children: [
                Icon(Icons.chat_bubble_outline_rounded, size: 16, color: z.heroText),
                const SizedBox(width: 10),
                Expanded(child: Text('“$question”', overflow: TextOverflow.ellipsis, style: TextStyle(color: z.heroText, fontSize: 14))),
              ]),
            ),
          ),
        ),
        const SizedBox(height: 14),
        ZButton(label: 'Open Copilot', expand: true, onPressed: () => s.go(AppRoute.copilot)),
      ]),
    );
  }
}
