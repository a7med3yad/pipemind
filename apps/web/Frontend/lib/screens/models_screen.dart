import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../platform/files.dart';
import '../widgets/common.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';

class ModelsScreen extends StatefulWidget {
  const ModelsScreen({super.key});

  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  List<MlModel> _models = [];
  MlModel? _selected;
  String? _datasetId;
  int _selectionRequest = 0;
  Map<String, dynamic>? _versions;
  bool _loading = true;
  bool _downloading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load();
    });
  }

  Future<void> _load() async {
    final s = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final paged = await s.api.listModels(page: 1, pageSize: 50);
      if (!mounted) return;
      _models = paged.items;
      if (_models.isNotEmpty) {
        final pick = _models.where((m) => m.id == (_selected?.id ?? s.selectedModelId)).firstOrNull ??
            _models.where((m) => m.isSelected).firstOrNull ??
            _models.first;
        await _select(pick.id, silent: true);
      } else {
        _selected = null;
        _versions = null;
      }
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _select(String id, {bool silent = false}) async {
    final s = context.read<AppState>();
    final request = ++_selectionRequest;
    try {
      final detail = await s.api.getModel(id);
      Map<String, dynamic>? versions;
      try {
        versions = await s.api.getModelVersions(id);
      } on ApiException {
        versions = null;
      }
      if (!mounted || request != _selectionRequest) return;
      setState(() {
        _selected = detail;
        _versions = versions;
        _datasetId = null;
      });
      try {
        final experiment = await s.api.getExperiment(detail.experimentId);
        if (mounted && request == _selectionRequest) {
          setState(() => _datasetId = experiment.datasetId);
        }
      } on ApiException {
        // Run metadata can be unavailable independently of the model artifact.
      }
    } on ApiException catch (e) {
      if (!silent && mounted) toast(context, e.message, error: true);
    }
  }

  Future<void> _downloadBundle(MlModel m) async {
    final s = context.read<AppState>();
    setState(() => _downloading = true);
    try {
      final file = await s.api.downloadModel(m.id, '${m.modelName.replaceAll(' ', '_')}_bundle.zip');
      await saveDownload(file.bytes, file.fileName, extensions: const ['zip']);
      if (mounted) toast(context, 'Downloaded ${file.fileName}');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;

    final body = PageBody(
      maxWidth: 1240,
      gap: 20,
      children: [
        if (_loading)
          const Padding(padding: EdgeInsets.all(32), child: Center(child: CircularProgressIndicator()))
        else if (_error != null)
          ZCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_error!, style: TextStyle(color: z.errorFg, fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              ZButton(label: 'Retry', style: ZButtonStyle.outline, onPressed: _load),
            ]),
          )
        else if (_models.isEmpty)
          ZCard(
            child: Row(children: [
              Expanded(
                child: Text(
                  'No trained ML models yet. Complete an AutoML experiment to compare candidates and export models.',
                  style: TextStyle(color: z.textMuted, fontSize: 14),
                ),
              ),
              ZButton(label: 'Start AutoML', onPressed: () => s.openExperiments()),
            ]),
          )
        else ...[
          _listCard(context),
          if (_selected != null) _detailCard(context, _selected!),
        ],
      ],
    );

    return AppShell(
      breadcrumb: 'PipeMind AutoML',
      title: 'Trained Models',
      actions: [
        ZButton(label: 'Refresh', style: ZButtonStyle.outline, icon: Icons.refresh_rounded, onPressed: _loading ? null : _load),
        ZButton(label: 'Experiments', style: ZButtonStyle.secondary, icon: Icons.science_outlined, onPressed: () => s.go(AppRoute.experiments)),
      ],
      mobile: MobileChrome(
        title: 'Models',
        tabBar: true,
        actions: [MobileIconButton(icon: Icons.refresh_rounded, label: 'Refresh', onPressed: _load)],
        body: body,
      ),
      child: body,
    );
  }

  Widget _listCard(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('Model Comparison', subtitle: '${_models.length} model(s)'),
        const SizedBox(height: 12),
        for (final m in _models)
          InkWell(
            onTap: () => _select(m.id),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: _selected?.id == m.id ? z.brandSoft : z.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _selected?.id == m.id ? z.brand : z.border),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${m.modelName} · ${m.algorithm}', style: TextStyle(color: z.text, fontWeight: FontWeight.w600)),
                    Text(
                      '${m.taskType ?? 'ML'} · target: ${m.targetColumn ?? '—'} · ${fmtRelative(m.createdAt)}',
                      style: TextStyle(color: z.textMuted, fontSize: 12.5),
                    ),
                  ]),
                ),
                if (m.validationScore != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Text('${m.primaryMetric ?? 'val'}: ${m.validationScore!.toStringAsFixed(4)}', style: TextStyle(color: z.text, fontSize: 13)),
                  ),
                Pill(m.isSelected ? 'Selected' : 'Candidate', tone: m.isSelected ? Tone.success : Tone.neutral),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _detailCard(BuildContext context, MlModel m) {
    final z = context.z;
    final s = context.watch<AppState>();
    final dataset = s.datasets.where((d) => d.id == _datasetId).firstOrNull;
    final candidates = (_versions?['models'] as List? ?? []).whereType<Map>().toList();
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader(
          m.modelName,
          subtitle: 'Algorithm: ${m.algorithm} · Target: ${m.targetColumn ?? 'N/A'} · Task: ${m.taskType ?? 'N/A'}',
          trailing: m.isSelected
              ? ZButton(
                  label: 'Download Pipeline Bundle',
                  icon: Icons.download_rounded,
                  loading: _downloading,
                  onPressed: _downloading ? null : () => _downloadBundle(m),
                )
              : null,
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 12, runSpacing: 10, children: [
          if (dataset != null) Tag('Dataset: ${dataset.name}'),
          if (m.createdAt != null) Tag('Created ${fmtDate(m.createdAt)}'),
          ZLink('Training run', onTap: () => context.read<AppState>().openExperiments(experimentId: m.experimentId)),
          Pill('Primary metric: ${m.primaryMetric ?? 'N/A'}', tone: Tone.brand),
          if (m.validationScore != null) Pill('Validation: ${m.validationScore!.toStringAsFixed(4)}', tone: Tone.success),
          if (m.testScore != null) Pill('Held-out Test: ${m.testScore!.toStringAsFixed(4)}', tone: Tone.success),
          if (m.criticVerdict != null) Pill('Critic: ${m.criticVerdict}', tone: m.criticVerdict == 'accept' ? Tone.success : Tone.warn),
        ]),
        if (m.criticWarning != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(8)),
            child: Text(m.criticWarning!, style: TextStyle(color: z.warnFg, fontSize: 13)),
          ),
        ],
        if (m.metrics != null) ...[
          const SizedBox(height: 16),
          const SectionHeader('Recorded Metrics', size: 15),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(8), border: Border.all(color: z.border)),
            child: SelectableText(const JsonEncoder.withIndent('  ').convert(m.metrics), style: TextStyle(color: z.textSecondary, fontSize: 12.5, fontFamily: 'monospace')),
          ),
        ],
        if (m.manifest != null) ...[
          const SizedBox(height: 16),
          const SectionHeader('Artifact Manifest', size: 15),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(8), border: Border.all(color: z.border)),
            child: SelectableText(const JsonEncoder.withIndent('  ').convert(m.manifest), style: TextStyle(color: z.textSecondary, fontSize: 12.5, fontFamily: 'monospace')),
          ),
        ],
        if (candidates.isNotEmpty) ...[
          const SizedBox(height: 16),
          SectionHeader('Experiment Candidate Versions', subtitle: '${candidates.length} candidate(s)', size: 15),
          const SizedBox(height: 6),
          for (final c in candidates)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text('${c['model_name']} (${c['algorithm']}) — ${jsonEncode(c['metrics'])}', style: TextStyle(color: z.textMuted, fontSize: 12.5)),
            ),
        ],
      ]),
    );
  }
}
