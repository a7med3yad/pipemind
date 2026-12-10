import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  PagedResponse<MlModel>? _models;
  PagedResponse<MlExperiment>? _experiments;
  String? _modelError;
  String? _experimentError;

  @override
  void initState() {
    super.initState();
    final api = context.read<AppState>().api;
    _loadModels(api);
    _loadExperiments(api);
  }

  Future<void> _loadModels(ZAnalystApi api) async {
    try {
      final models = await api.listModels(pageSize: 5);
      if (mounted) setState(() => _models = models);
    } on ApiException catch (e) {
      if (mounted) setState(() => _modelError = e.message);
    }
  }

  Future<void> _loadExperiments(ZAnalystApi api) async {
    try {
      final experiments = await api.listExperiments(pageSize: 5);
      if (mounted) setState(() => _experiments = experiments);
    } on ApiException catch (e) {
      if (mounted) setState(() => _experimentError = e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final datasets = _visibleDatasets(s);

    final content = PageBody(
      maxWidth: 1240,
      padding: EdgeInsets.all(isMobileLayout(context) ? 16 : 28),
      children: [
        ZCard(
          color: z.hero,
          padding: const EdgeInsets.all(24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Welcome back', style: heading(36, color: z.heroText)),
            const SizedBox(height: 8),
            Text('Your workspace for intelligent data analysis and machine learning.',
                style: TextStyle(color: z.heroTextMuted, fontSize: 16)),
            const SizedBox(height: 20),
            Wrap(spacing: 12, runSpacing: 10, children: [
              ZButton(label: 'Upload dataset', icon: Icons.upload_outlined, onPressed: () => s.go(AppRoute.upload)),
              ZButton(label: 'Start AutoML', style: ZButtonStyle.outline, onPressed: () => s.openExperiments()),
            ]),
          ]),
        ),
        _pair(
          _feature(context, 'AutoML', 'Train and evaluate models from your datasets.', Icons.science_outlined,
              () => s.openExperiments()),
          _feature(context, 'Trained Models', 'Compare results and download available models.', Icons.model_training_outlined,
              () => s.go(AppRoute.models)),
        ),
        const SectionHeader('Workspace overview'),
        Wrap(spacing: 10, runSpacing: 10, children: [
          if (!s.datasetsLoading && s.datasetsError == null) Tag('${datasets.length} datasets'),
          if (_models != null) Tag('${_models!.totalCount} trained models'),
          if (_experiments != null) Tag('${_experiments!.totalCount} experiments'),
          if (_experiments?.hasNext == false)
            Tag('${_experiments!.items.where((run) => run.isActive).length} active runs'),
        ]),
        _pair(
          _section('Recent datasets', [
            if (s.datasetsLoading) const LinearProgressIndicator()
            else if (s.datasetsError != null) ErrorBanner(s.datasetsError!)
            else if (datasets.isEmpty) const Text('Upload a dataset to get started.')
            else for (final d in ([...datasets]
              ..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)))).take(4))
                _DatasetRow(dataset: d),
          ]),
          _section('Recent models', [
            if (_modelError != null) ErrorBanner(_modelError!)
            else if (_models == null) const LinearProgressIndicator()
            else if (_models!.items.isEmpty) const Text('Completed models will appear here.')
            else for (final m in _models!.items)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(m.modelName.isEmpty ? m.algorithm : m.modelName),
                subtitle: Text([
                  if (m.algorithm.isNotEmpty) m.algorithm,
                  if (m.primaryMetric != null && (m.testScore ?? m.validationScore) != null)
                    '${m.primaryMetric} ${fmtNum(m.testScore ?? m.validationScore, decimals: 3)}',
                  if (m.createdAt != null) fmtDate(m.createdAt),
                ].join(' · ')),
                onTap: () => s.openModel(m.id),
              ),
          ]),
        ),
        _section('Recent activity', [
          if (_experimentError != null) ErrorBanner(_experimentError!)
          else if (_experiments == null) const LinearProgressIndicator()
          else if (_experiments!.items.isEmpty) const Text('Training runs will appear here.')
          else for (final e in _experiments!.items)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(e.name),
              subtitle: Text('${e.status} · ${fmtDate(e.createdAt)}'),
              onTap: () => s.openExperiments(datasetId: e.datasetId, experimentId: e.id),
            ),
        ]),
      ],
    );
    return AppShell(
      breadcrumb: 'Workspace',
      title: 'Overview',
      mobile: MobileChrome(title: 'Overview', tabBar: true, body: content),
      child: content,
    );
  }

  Widget _pair(Widget first, Widget second) => LayoutBuilder(
    builder: (context, constraints) => constraints.maxWidth < 630
      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [first, const SizedBox(height: 16), second])
      : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: first), const SizedBox(width: 16), Expanded(child: second),
        ]),
  );

  Widget _feature(BuildContext context, String title, String detail, IconData icon, VoidCallback open) =>
      ZCard(child: ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon, color: context.z.link),
        title: Text(title, style: heading(19, color: context.z.text)),
        subtitle: Text(detail),
        trailing: const Icon(Icons.arrow_forward_rounded),
        onTap: open,
      ));

  Widget _section(String title, List<Widget> children) => ZCard(
    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(title, size: 17),
      const SizedBox(height: 10),
      ...children,
    ]),
  );
}

class DatasetsScreen extends StatelessWidget {
  const DatasetsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final allDatasets = _visibleDatasets(s);
    final query = s.searchQuery.trim().toLowerCase();
    final datasets = allDatasets.where((d) =>
        d.name.toLowerCase().contains(query) || d.originalFileName.toLowerCase().contains(query)).toList();
    final content = PageBody(
      maxWidth: 1040,
      padding: EdgeInsets.all(isMobileLayout(context) ? 16 : 28),
      children: [
        Wrap(spacing: 12, runSpacing: 10, children: [
          ZButton(label: 'Upload dataset', icon: Icons.upload_outlined, onPressed: () => s.go(AppRoute.upload)),
          ZButton(label: 'Refresh', style: ZButtonStyle.outline, onPressed: s.datasetsLoading ? null : s.refreshDatasets),
          if (query.isNotEmpty) ZButton(label: 'Clear search', style: ZButtonStyle.outline, onPressed: () => s.setSearch('')),
        ]),
        ZCard(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (s.datasetsLoading) const LinearProgressIndicator(),
          if (s.datasetsError != null) ErrorBanner(s.datasetsError!),
          if (!s.datasetsLoading && s.datasetsError == null && datasets.isEmpty)
            Text(allDatasets.isEmpty
                ? 'Upload a CSV or Excel file to review its columns and check data quality.'
                : 'No datasets match your search.'),
          for (final d in datasets) _DatasetRow(dataset: d),
        ])),
      ],
    );
    return AppShell(
      breadcrumb: 'Workspace',
      title: 'Datasets',
      mobile: MobileChrome(title: 'Datasets', tabBar: true, body: content),
      child: content,
    );
  }
}

List<Dataset> _visibleDatasets(AppState state) =>
    state.datasets.where((dataset) => dataset.status != 'Deleted').toList();

class _DatasetRow extends StatelessWidget {
  const _DatasetRow({required this.dataset});

  final Dataset dataset;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(dataset.name.isEmpty ? dataset.originalFileName : dataset.name),
    subtitle: Text([
      dataset.fileFormat.toUpperCase(),
      fmtBytes(dataset.fileSizeBytes),
      if (dataset.rowCount != null) '${fmtInt(dataset.rowCount)} rows',
      if (dataset.columnCount != null) '${fmtInt(dataset.columnCount)} columns',
      if (dataset.createdAt != null) fmtDate(dataset.createdAt),
    ].where((value) => value.isNotEmpty).join(' · ')),
    trailing: Tag(dataset.status),
    onTap: () async {
      final s = context.read<AppState>();
      try {
        await s.openDataset(dataset.id, goTo: AppRoute.profile);
      } on ApiException catch (e) {
        if (context.mounted) toast(context, e.message, error: true);
      }
    },
  );
}
