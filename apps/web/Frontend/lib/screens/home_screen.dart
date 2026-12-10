import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/modules.dart';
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
      actions: [ZButton(label: 'New analysis', icon: Icons.add_rounded, onPressed: () => s.go(AppRoute.upload))],
      mobile: const MobileChrome(header: MobileHomeHeader(), body: MobileHome(), tabBar: true),
      child: PageBody(gap: 28, children: [
        const _ModuleSection(),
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

class _ModuleSection extends StatelessWidget {
  const _ModuleSection();

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final s = context.read<AppState>();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Choose an analytics module', subtitle: 'Every module follows the same guided workflow — learn one, you know them all.', size: 20),
      const SizedBox(height: 14),
      LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 600 ? 2 : 1);
        final w = (c.maxWidth - (cols - 1) * 20) / cols;
        return Wrap(spacing: 20, runSpacing: 20, children: [
          for (final m in AnalyticsModule.values)
            SizedBox(
              width: w,
              child: ZCard(
                padding: const EdgeInsets.all(24),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Row(children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(color: m.soft(z), borderRadius: BorderRadius.circular(12)),
                      child: Icon(m.icon, color: m.accent, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(m.title, style: heading(20, color: z.text)),
                        Text('Pre-built · ready out of the box', style: TextStyle(color: z.textMuted, fontSize: 13)),
                      ]),
                    ),
                  ]),
                  const SizedBox(height: 16),
                  Text(m.description, style: TextStyle(color: z.textSecondary, fontSize: 14, height: 1.5)),
                  const SizedBox(height: 16),
                  Wrap(spacing: 6, runSpacing: 6, children: [for (final k in m.kpiChips) Tag(k)]),
                  const SizedBox(height: 20),
                  ZButton(label: 'Start ${m.label} analysis →', expand: true, onPressed: () => s.go(AppRoute.upload, module: m)),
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
      ('Upload CSV / Excel', 'Drag a file in. No ERP connection needed.'),
      ('Automatic profiling', 'Missing values, duplicates and types are checked for you.'),
      ('Smart column mapping', 'PipeMind suggests fields; you confirm.'),
      ('Dashboards + Copilot', 'KPIs, charts, reports and plain-language answers.'),
    ];
    return ZCard(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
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
                  decoration: BoxDecoration(color: z.salesSoft, borderRadius: BorderRadius.circular(8)),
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
      'Mapping columns' => AppRoute.mapping,
      _ => AppRoute.dashboard,
    };
    try {
      final full = await s.openDataset(d.id);
      s.go(route, module: s.moduleOf(full));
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
        .where((d) => q.isEmpty || d.originalFileName.toLowerCase().contains(q) || d.name.toLowerCase().contains(q) || s.moduleOf(d).label.toLowerCase().contains(q))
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
        title: q.isEmpty ? 'No analyses yet' : 'No matches',
        message: q.isEmpty ? 'Pick a module above and upload a CSV or Excel file to start.' : 'No dataset matches “${s.searchQuery}”.',
      );
    } else {
      body = ZTable(
        minWidth: 600,
        columns: const ['Dataset', 'Module', 'Status', 'Updated', ''],
        rows: [
          for (final d in rows)
            [
              Text(d.originalFileName, overflow: TextOverflow.ellipsis, style: cellText(context, strong: true)),
              Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 8, height: 8, decoration: BoxDecoration(color: s.moduleOf(d).accent, shape: BoxShape.circle)),
                const SizedBox(width: 8),
                Text(s.moduleOf(d).label, style: cellText(context)),
              ]),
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
            q.isEmpty ? 'Recent analysis sessions' : 'Search results',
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
                  columns: const ['Dataset', 'Module', 'Rows', 'Status', 'Created'],
                  rows: [
                    for (final d in s.datasets)
                      [
                        Text(d.originalFileName, overflow: TextOverflow.ellipsis, style: cellText(ctx, strong: true)),
                        Text(s.moduleOf(d).label, style: cellText(ctx)),
                        Text(fmtInt(d.rowCount), style: cellText(ctx)),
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
    final question = switch (s.module) {
      AnalyticsModule.sales => 'Which region brings in the most revenue?',
      AnalyticsModule.hr => 'Which department has the highest turnover?',
      AnalyticsModule.marketing => 'Which channel has the lowest cost per lead?',
    };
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
          Expanded(child: Text('AI Copilot — free & built in', style: heading(18, color: z.heroText))),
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
