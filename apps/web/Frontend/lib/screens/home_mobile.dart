import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';

/// Opens a dataset at the workflow step it was left at.
Future<void> openSession(BuildContext context, AppState s, Dataset d) async {
  final route = switch (s.sessionStatus(d).label) {
    'File rejected' || 'Profiling' || 'Cleaning' => AppRoute.profile,
    _ => AppRoute.dashboard,
  };
  try {
    await s.openDataset(d.id);
    s.go(route);
  } catch (e) {
    if (context.mounted) toast(context, e.toString(), error: true);
  }
}

/// Short status label for narrow rows.
String shortStatus(String label) => switch (label) {
      'Results available' => 'Results',
      'Mapping columns' => 'Mapping',
      'File rejected' => 'Rejected',
      _ => label,
    };

/// Bottom sheet with recent dataset activity (the API has no notifications).
void showActivitySheet(BuildContext context) {
  final s = context.read<AppState>();
  showMobileSheet(
    context,
    title: 'Recent activity',
    builder: (ctx) => Column(children: [
      if (s.datasets.isEmpty) Padding(padding: const EdgeInsets.all(16), child: Text('No activity yet.', style: TextStyle(color: ctx.z.textMuted))),
      for (final d in s.datasets.take(8))
        MobileListRow(
          dot: ctx.z.brand,
          title: d.originalFileName,
          subtitle: '${s.sessionStatus(d).label} · ${fmtRelative(d.lastActivity)}',
          chevron: true,
          onTap: () {
            Navigator.pop(ctx);
            openSession(context, s, d);
          },
        ),
    ]),
  );
}

class MobileHomeHeader extends StatelessWidget {
  const MobileHomeHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
      child: Row(children: [
        Image.asset(
          Theme.of(context).brightness == Brightness.dark || z.onRed ? 'assets/images/logo_mark_light.png' : 'assets/images/logo_mark.png',
          width: 38,
          height: 38,
          filterQuality: FilterQuality.medium,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(greeting(), style: TextStyle(color: z.textMuted, fontSize: 12)),
            Text(s.user?.firstName ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: heading(20, color: z.text)),
          ]),
        ),
        MobileIconButton(
          icon: Icons.notifications_none_rounded,
          label: 'Notifications',
          badge: s.datasets.take(6).any((d) => d.status == 'Failed' || d.status == 'Profiling'),
          onPressed: () => showActivitySheet(context),
        ),
        const SizedBox(width: 10),
        Semantics(
          button: true,
          label: 'Account',
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => s.go(AppRoute.settings),
            child: CircleAvatar(radius: 20, backgroundColor: z.brand, child: Text(s.user?.initials ?? '?', style: TextStyle(color: z.onBrand, fontWeight: FontWeight.w700, fontSize: 14))),
          ),
        ),
      ]),
    );
  }
}

class MobileHome extends StatefulWidget {
  const MobileHome({super.key});

  @override
  State<MobileHome> createState() => _MobileHomeState();
}

class _MobileHomeState extends State<MobileHome> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final unfinished = s.datasets.where((d) => const {'Mapping columns', 'Profiling', 'Cleaning'}.contains(s.sessionStatus(d).label)).firstOrNull;

    // KPIs already calculated in this session, newest dataset first.
    final dash = (s.currentDatasetId != null ? s.dashboards[s.currentDatasetId] : null) ?? s.dashboards.values.firstOrNull;
    final kpis = dash?.kpis.where((k) => k.available).take(2).toList() ?? [];

    final sessions = _showAll ? s.datasets : s.datasets.take(5).toList();

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (unfinished != null) ...[
        _ContinueCard(dataset: unfinished),
        const SizedBox(height: 16),
      ],
      const MobileSectionTitle('Quick launch'),
      const SizedBox(height: 10),
      MobileGrid(children: [
        MobileCard(
          onTap: () => s.go(AppRoute.experiments),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(10)),
              child: Icon(Icons.science_outlined, color: z.link, size: 20),
            ),
            const SizedBox(height: 10),
            Text('AutoML', style: TextStyle(color: z.text, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('Train & evaluate models', style: TextStyle(color: z.textMuted, fontSize: 12)),
          ]),
        ),
        MobileCard(
          onTap: () => s.go(AppRoute.models),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(10)),
              child: Icon(Icons.model_training_outlined, color: z.link, size: 20),
            ),
            const SizedBox(height: 10),
            Text('Trained Models', style: TextStyle(color: z.text, fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 2),
            Text('Compare & export', style: TextStyle(color: z.textMuted, fontSize: 12)),
          ]),
        ),
      ]),
      const SizedBox(height: 14),
      const MobileSectionTitle('Start a new analysis'),
      const SizedBox(height: 10),
      MobileCard(
        onTap: () => s.go(AppRoute.upload),
        child: Row(children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(11)),
            child: Icon(Icons.upload_file_rounded, color: z.link, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Analyze any dataset', style: TextStyle(color: z.text, fontSize: 15, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text('Upload any CSV or Excel file for instant KPIs & charts.', style: TextStyle(color: z.textMuted, fontSize: 12.5, height: 1.4)),
            ]),
          ),
          const SizedBox(width: 8),
          ZButton(label: 'Upload', height: 36, onPressed: () => s.go(AppRoute.upload)),
        ]),
      ),
      if (kpis.isNotEmpty) ...[
        const SizedBox(height: 16),
        MobileSectionTitle('Key KPIs', action: 'Open', onAction: () => s.go(AppRoute.dashboard)),
        const SizedBox(height: 10),
        MobileGrid(children: [for (final k in kpis) MobileKpiTile(label: k.label, value: '${k.value}${k.suffix}', delta: k.delta, deltaUp: k.deltaUp, caption: k.caption)]),
      ],
      const SizedBox(height: 16),
      MobileListCard(
        title: 'Recent sessions',
        action: s.datasets.length > 5 ? (_showAll ? 'Show less' : 'See all') : null,
        onAction: () => setState(() => _showAll = !_showAll),
        trailing: IconButton(tooltip: 'Refresh', onPressed: s.refreshDatasets, icon: Icon(Icons.refresh_rounded, size: 18, color: z.textMuted)),
        rows: [
          if (s.datasetsLoading && s.datasets.isEmpty) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator(strokeWidth: 2.5))),
          if (s.datasetsError != null && s.datasets.isEmpty) Padding(padding: const EdgeInsets.all(16), child: ErrorBanner(s.datasetsError!, onRetry: s.refreshDatasets)),
          if (!s.datasetsLoading && s.datasetsError == null && s.datasets.isEmpty)
            Padding(padding: const EdgeInsets.fromLTRB(16, 4, 16, 18), child: Text('No analyses yet. Tap + to upload a CSV or Excel file.', style: TextStyle(color: z.textMuted, fontSize: 13))),
          for (final d in sessions)
            MobileListRow(
              dot: z.brand,
              title: d.originalFileName,
              subtitle: '${d.rowCount != null ? '${fmtInt(d.rowCount)} rows · ' : ''}${fmtRelative(d.lastActivity)}',
              trailing: Pill(shortStatus(s.sessionStatus(d).label), tone: toneFrom(s.sessionStatus(d).tone)),
              onTap: () => openSession(context, s, d),
            ),
        ],
      ),
    ]);
  }
}

class _ContinueCard extends StatelessWidget {
  const _ContinueCard({required this.dataset});
  final Dataset dataset;

  @override
  Widget build(BuildContext context) {
    final s = context.read<AppState>();
    final z = context.z;
    final label = s.sessionStatus(dataset).label;
    final (step, stepName) = label == 'Mapping columns' ? (3, 'Map columns') : (2, 'Profile & quality');
    return MobileCard(
      color: z.outlineBg,
      borderColor: z.brand,
      padding: const EdgeInsets.all(16),
      onTap: () => openSession(context, s, dataset),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('CONTINUE WHERE YOU LEFT OFF', style: TextStyle(color: z.link, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
        const SizedBox(height: 10),
        Text(dataset.originalFileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: z.text, fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        MobileProgress(done: step),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Text('$stepName (step $step of 4)', style: TextStyle(color: z.textSecondary, fontSize: 13))),
          Text('Resume →', style: TextStyle(color: z.text, fontSize: 13, fontWeight: FontWeight.w700)),
        ]),
      ]),
    );
  }
}
