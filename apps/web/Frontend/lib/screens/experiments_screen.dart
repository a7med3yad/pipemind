import 'dart:async';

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

class ExperimentsScreen extends StatefulWidget {
  const ExperimentsScreen({super.key, this.historyOnly = false});

  final bool historyOnly;

  @override
  State<ExperimentsScreen> createState() => _ExperimentsScreenState();
}

class _ExperimentsScreenState extends State<ExperimentsScreen> {
  final _nameCtrl = TextEditingController();
  final _objCtrl = TextEditingController();
  final _correctionCtrl = TextEditingController();
  final Map<int, TextEditingController> _clarificationCtrls = {};

  String? _datasetId;
  List<MlExperiment> _experiments = [];
  MlExperiment? _selected;
  Map<String, dynamic>? _logs;
  bool _loading = true;
  bool _creating = false;
  bool _acting = false;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final s = context.read<AppState>();
      _datasetId = s.experimentDatasetId ?? s.currentDatasetId ?? (s.datasets.isNotEmpty ? s.datasets.first.id : null);
      _load(selectId: s.selectedExperimentId);
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    _nameCtrl.dispose();
    _objCtrl.dispose();
    _correctionCtrl.dispose();
    for (final c in _clarificationCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load({String? selectId}) async {
    final s = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (s.datasets.isEmpty) await s.refreshDatasets();
      _datasetId ??= s.currentDatasetId ?? (s.datasets.isNotEmpty ? s.datasets.first.id : null);
      final paged = await s.api.listExperiments(page: 1, pageSize: 50);
      if (!mounted) return;
      _experiments = paged.items;
      final targetId = selectId ?? _selected?.id ?? s.selectedExperimentId;
      if (targetId != null) {
        await _select(targetId, silent: true);
        if (!mounted) return;
      }
      if (_selected?.id != targetId || targetId == null) {
        final first = _experiments.firstOrNull;
        if (first != null) {
          await _select(first.id, silent: true);
        } else {
          _selected = null;
          _logs = null;
        }
      }
      _schedulePoll();
    } on ApiException catch (e) {
      _error = e.message;
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _select(String id, {bool silent = false}) async {
    final s = context.read<AppState>();
    try {
      final detail = await s.api.getExperiment(id);
      Map<String, dynamic>? logs;
      try {
        logs = await s.api.getExperimentLogs(id);
      } on ApiException {
        logs = null;
      }
      if (!mounted) return;
      setState(() {
        _selected = detail;
        _logs = logs;
        final idx = _experiments.indexWhere((e) => e.id == detail.id);
        if (idx >= 0) _experiments[idx] = detail;
      });
      _schedulePoll();
    } on ApiException catch (e) {
      if (!silent && mounted) toast(context, e.message, error: true);
    }
  }

  void _schedulePoll() {
    _poll?.cancel();
    final sel = _selected;
    if (sel != null && sel.isActive) {
      _poll = Timer(const Duration(seconds: 4), () {
        if (mounted) _select(sel.id, silent: true);
      });
    }
  }

  Future<void> _createExperiment() async {
    final s = context.read<AppState>();
    final dsId = _selectedDataset(s.datasets.where((d) => d.status != 'Deleted').toList());
    final name = _nameCtrl.text.trim();
    final obj = _objCtrl.text.trim();
    if (dsId == null) {
      toast(context, 'Upload or select a dataset first.', error: true);
      return;
    }
    if (name.isEmpty || obj.isEmpty) {
      toast(context, 'Enter an experiment name and ML objective.', error: true);
      return;
    }
    setState(() => _creating = true);
    try {
      final created = await s.api.createExperiment(datasetId: dsId, name: name, objective: obj);
      if (!mounted) return;
      _nameCtrl.clear();
      _objCtrl.clear();
      toast(context, 'Experiment started.');
      await _load(selectId: created.id);
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  Future<void> _approve({required bool approved, String? correction, List<String>? answers}) async {
    final sel = _selected;
    if (sel == null) return;
    final s = context.read<AppState>();
    setState(() => _acting = true);
    try {
      final updated = await s.api.approveExperiment(sel.id, approved: approved, correction: correction, answers: answers);
      _correctionCtrl.clear();
      for (final c in _clarificationCtrls.values) {
        c.clear();
      }
      if (!mounted) return;
      setState(() => _selected = updated);
      _schedulePoll();
      toast(context, approved ? 'Decision submitted — resuming AutoML.' : 'Correction submitted.');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _resumeFailed() async {
    final sel = _selected;
    if (sel == null) return;
    final s = context.read<AppState>();
    setState(() => _acting = true);
    try {
      final updated = await s.api.resumeExperiment(sel.id, retryFailed: true);
      if (mounted) {
        setState(() => _selected = updated);
        _schedulePoll();
        toast(context, 'Retrying failed stage.');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Future<void> _cancel() async {
    final sel = _selected;
    if (sel == null) return;
    final ok = await confirm(
      context,
      title: 'Cancel experiment?',
      message: 'Are you sure you want to cancel "${sel.name}"?',
      confirmLabel: 'Cancel run',
      danger: true,
    );
    if (!ok || !mounted) return;
    final s = context.read<AppState>();
    setState(() => _acting = true);
    try {
      final updated = await s.api.cancelExperiment(sel.id);
      if (mounted) {
        setState(() => _selected = updated);
        _schedulePoll();
        toast(context, 'Experiment cancelled.');
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _acting = false);
    }
  }

  Tone _statusTone(String st) => switch (st) {
        'Completed' => Tone.success,
        'Failed' || 'Cancelled' => Tone.error,
        'AwaitingApproval' => Tone.warn,
        'Pending' => Tone.neutral,
        _ => Tone.brand,
      };

  @override
  Widget build(BuildContext context) {
    final s = context.watch<AppState>();
    final z = context.z;
    final datasets = s.datasets.where((d) => d.status != 'Deleted').toList();

    final content = PageBody(
      maxWidth: 1240,
      gap: 20,
      children: [
        if (!widget.historyOnly) _createCard(context, datasets),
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
        else if (_experiments.isEmpty)
          ZCard(
            child: Text(
              'No training runs yet. Start an AutoML experiment to build a model.',
              style: TextStyle(color: z.textMuted, fontSize: 14),
            ),
          )
        else ...[
          _historyCard(context),
          if (_selected != null) _detailCard(context, _selected!),
        ],
      ],
    );

    return AppShell(
      breadcrumb: 'PipeMind AutoML',
      title: widget.historyOnly ? 'Experiments' : 'AutoML',
      actions: [
        if (widget.historyOnly) ZButton(label: 'Start AutoML', onPressed: () => s.openExperiments()),
        ZButton(label: 'Refresh', style: ZButtonStyle.outline, icon: Icons.refresh_rounded, onPressed: _loading ? null : () => _load(selectId: _selected?.id)),
        ZButton(label: 'Trained Models', style: ZButtonStyle.secondary, icon: Icons.model_training_outlined, onPressed: () => s.go(AppRoute.models)),
      ],
      mobile: MobileChrome(
        title: widget.historyOnly ? 'Experiments' : 'AutoML',
        tabBar: true,
        actions: [
          MobileIconButton(icon: Icons.refresh_rounded, label: 'Refresh', onPressed: () => _load(selectId: _selected?.id)),
        ],
        body: content,
      ),
      child: content,
    );
  }

  String? _selectedDataset(List<Dataset> datasets) =>
      datasets.any((d) => d.id == _datasetId) ? _datasetId : datasets.firstOrNull?.id;

  Widget _createCard(BuildContext context, List<Dataset> datasets) {
    final s = context.read<AppState>();
    final datasetId = _selectedDataset(datasets);
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader('Configure a training run',
            subtitle: 'Select a dataset and describe what the model should learn. Review the generated plan before training.'),
        const SizedBox(height: 12),
        const Wrap(spacing: 8, runSpacing: 8, children: [
          Tag('Dataset'), Tag('Data review'), Tag('Configuration'),
          Tag('Training'), Tag('Evaluation'), Tag('Model artifact'),
        ]),
        const SizedBox(height: 16),
        if (datasetId == null)
          Wrap(spacing: 12, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Text('Upload a dataset first to start an experiment.', style: TextStyle(color: z.textMuted)),
            ZButton(label: 'Upload dataset', onPressed: () => context.read<AppState>().go(AppRoute.upload)),
          ])
        else ...[
          Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            ZSelect<String>(
              label: 'Dataset',
              width: 280,
              value: datasetId,
              items: datasets.map((d) => d.id).toList(),
              itemLabel: (id) => datasets.where((d) => d.id == id).firstOrNull?.name ?? id,
              onChanged: (v) => setState(() => _datasetId = v),
            ),
            SizedBox(
              width: 280,
              child: ZTextField(label: 'Experiment name', hint: 'e.g. Baseline classifier', controller: _nameCtrl),
            ),
          ]),
          Wrap(spacing: 10, runSpacing: 8, children: [
            ZButton(label: 'Preview columns', style: ZButtonStyle.outline, onPressed: () => _previewDataset(s, datasetId)),
            ZButton(label: 'Upload dataset', style: ZButtonStyle.outline, onPressed: () => s.go(AppRoute.upload)),
          ]),
          const SizedBox(height: 12),
          ZTextField(
            label: 'ML objective',
            hint: 'e.g. Predict the label column and compare models by macro F1',
            controller: _objCtrl,
            maxLines: 2,
            height: 70,
          ),
          const SizedBox(height: 14),
          Row(children: [
            ZButton(label: 'Launch AutoML Experiment', icon: Icons.play_arrow_rounded, loading: _creating, onPressed: _creating ? null : _createExperiment),
          ]),
        ],
      ]),
    );
  }

  Future<void> _previewDataset(AppState state, String datasetId) async {
    final preview = state.api.preview(datasetId);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Dataset preview'),
        content: SizedBox(
          width: 480,
          child: FutureBuilder<DatasetPreview>(
            future: preview,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                final error = snapshot.error;
                return Text(error is ApiException ? error.message : 'Could not load the dataset preview.');
              }
              final data = snapshot.data;
              if (data == null) return const LinearProgressIndicator();
              return SingleChildScrollView(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text('${fmtInt(data.rows)} rows · ${fmtInt(data.columns)} columns'),
                  const SizedBox(height: 12),
                  for (final name in data.columnNames)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(name),
                      subtitle: Text(data.dtypes[name] ?? 'Type unavailable'),
                    ),
                ]),
              );
            },
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Close')),
        ],
      ),
    );
  }

  Widget _historyCard(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('Experiment History', subtitle: '${_experiments.length} run(s)'),
        const SizedBox(height: 12),
        for (final exp in _experiments)
          InkWell(
            onTap: () => _select(exp.id),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: _selected?.id == exp.id ? z.brandSoft : z.surface2,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _selected?.id == exp.id ? z.brand : z.border),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(exp.name, style: TextStyle(color: z.text, fontWeight: FontWeight.w600, fontSize: 14)),
                    const SizedBox(height: 2),
                    Text(
                      '${exp.taskType ?? 'Pending task'} · ${exp.targetColumn ?? 'Target pending'} · ${fmtRelative(exp.createdAt)}',
                      style: TextStyle(color: z.textMuted, fontSize: 12.5),
                    ),
                  ]),
                ),
                if (exp.currentNode != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Text(exp.currentNode!, style: TextStyle(color: z.textFaint, fontSize: 12)),
                  ),
                Pill(exp.status, tone: _statusTone(exp.status)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _detailCard(BuildContext context, MlExperiment exp) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader(
          exp.name,
          subtitle: exp.objective,
          trailing: Wrap(spacing: 8, children: [
            Pill(exp.status, tone: _statusTone(exp.status)),
            if (!exp.isTerminal)
              ZButton(label: 'Cancel', style: ZButtonStyle.danger, height: 34, loading: _acting, onPressed: _acting ? null : _cancel),
            if (exp.status == 'Failed')
              ZButton(label: 'Retry failed stage', style: ZButtonStyle.outline, height: 34, loading: _acting, onPressed: _acting ? null : _resumeFailed),
          ]),
        ),
        if (exp.taskType != null || exp.targetColumn != null || exp.currentNode != null) ...[
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (exp.taskType != null) Tag(exp.taskType!),
            if (exp.targetColumn != null) Tag('Target: ${exp.targetColumn}'),
            if (exp.currentNode != null) Tag('Stage: ${exp.currentNode}'),
          ]),
        ],
        if (exp.errorMessage != null) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: z.errorBg, borderRadius: BorderRadius.circular(10)),
            child: Text(exp.errorMessage!, style: TextStyle(color: z.errorFg, fontSize: 13)),
          ),
        ],
        if (exp.isWaitingApproval) ...[
          const SizedBox(height: 16),
          _approvalPanel(context, exp.pendingInterrupt!),
        ],
        if (exp.results != null) ...[
          const SizedBox(height: 16),
          _resultsPanel(context, exp.results!),
        ],
        if (_logs != null) ...[
          const SizedBox(height: 16),
          _logsPanel(context, _logs!),
        ],
      ]),
    );
  }

  Widget _approvalPanel(BuildContext context, Map<String, dynamic> interrupt) {
    final z = context.z;
    final kind = interrupt['kind']?.toString() ?? 'approval';

    if (kind == 'clarification') {
      final questions = (interrupt['questions'] as List? ?? []).map((e) => e.toString()).toList();
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: z.warnFg.withValues(alpha: 0.4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Clarification Needed (${interrupt['stage'] ?? 'PipeMind'})', style: heading(15, color: z.warnFg)),
          const SizedBox(height: 10),
          for (var i = 0; i < questions.length; i++) ...[
            ZTextField(
              label: questions[i],
              controller: _clarificationCtrls.putIfAbsent(i, () => TextEditingController()),
              hint: 'Your answer...',
            ),
            const SizedBox(height: 10),
          ],
          Row(children: [
            ZButton(
              label: 'Submit Answers',
              loading: _acting,
              onPressed: _acting
                  ? null
                  : () {
                      final answers = [for (var i = 0; i < questions.length; i++) _clarificationCtrls[i]?.text.trim() ?? ''];
                      if (answers.any((a) => a.isEmpty)) {
                        toast(context, 'Please answer all clarification questions.', error: true);
                        return;
                      }
                      _approve(approved: true, answers: answers);
                    },
            ),
          ]),
        ]),
      );
    }

    if (kind == 'assessment_approval') {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: z.warnFg.withValues(alpha: 0.4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Approve Task & Target Assessment', style: heading(15, color: z.warnFg)),
          const SizedBox(height: 8),
          Text('Objective: ${interrupt['objective'] ?? ''}'),
          Text('Task type: ${interrupt['task_type'] ?? ''} · Target column: ${interrupt['target_column'] ?? ''}'),
          if (interrupt['target_source'] != null) Text('Target source: ${interrupt['target_source']}'),
          const SizedBox(height: 10),
          ZTextField(label: 'Optional correction (only if declining)', controller: _correctionCtrl, hint: 'e.g. Use column churned instead of exited'),
          const SizedBox(height: 12),
          Wrap(spacing: 10, children: [
            ZButton(label: 'Approve & Continue', loading: _acting, onPressed: _acting ? null : () => _approve(approved: true)),
            ZButton(
              label: 'Decline with Correction',
              style: ZButtonStyle.outline,
              loading: _acting,
              onPressed: _acting
                  ? null
                  : () {
                      if (_correctionCtrl.text.trim().isEmpty) {
                        toast(context, 'Enter a correction message when declining.', error: true);
                        return;
                      }
                      _approve(approved: false, correction: _correctionCtrl.text.trim());
                    },
            ),
          ]),
        ]),
      );
    }

    if (kind == 'optimization_approval') {
      final eligible = (interrupt['eligible_models'] as List? ?? []).join(', ');
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: z.warnFg.withValues(alpha: 0.4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Optional Bounded Hyperparameter Optimization', style: heading(15, color: z.warnFg)),
          const SizedBox(height: 8),
          Text('Eligible models: $eligible (max ${interrupt['max_trainings'] ?? 3} extra trainings)'),
          const SizedBox(height: 12),
          Wrap(spacing: 10, children: [
            ZButton(label: 'Run Optimization', loading: _acting, onPressed: _acting ? null : () => _approve(approved: true)),
            ZButton(label: 'Skip Optimization', style: ZButtonStyle.secondary, loading: _acting, onPressed: _acting ? null : () => _approve(approved: false)),
          ]),
        ]),
      );
    }

    // final_approval
    final fr = interrupt['final_result'] is Map ? Map<String, dynamic>.from(interrupt['final_result'] as Map) : <String, dynamic>{};
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(12), border: Border.all(color: z.brand)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('Final Model Approval & Pipeline Export', style: heading(15, color: z.text)),
        const SizedBox(height: 8),
        Text('Best model: ${fr['best_model_name'] ?? 'Unknown'} (${fr['primary_metric'] ?? 'metric'}: val=${fr['best_metric_value']}, test=${fr['best_test_metric_value']})'),
        Text('Critic verdict: ${interrupt['critic_verdict'] ?? 'N/A'}'),
        if (interrupt['critic_warning'] != null) ...[
          const SizedBox(height: 6),
          Text('Warning: ${interrupt['critic_warning']}', style: TextStyle(color: z.errorFg, fontWeight: FontWeight.w600)),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 10, children: [
          ZButton(label: 'Approve & Export Model', loading: _acting, onPressed: _acting ? null : () => _approve(approved: true)),
          ZButton(label: 'Reject Result', style: ZButtonStyle.danger, loading: _acting, onPressed: _acting ? null : () => _approve(approved: false)),
        ]),
      ]),
    );
  }

  Widget _resultsPanel(BuildContext context, Map<String, dynamic> res) {
    final z = context.z;
    final models = (res['models'] as List? ?? []).whereType<Map>().toList();
    final metric = res['primary_metric']?.toString() ?? 'score';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(
        'Model Leaderboard',
        subtitle: 'Best: ${res['best_model_name']} · $metric = ${res['best_metric_value']} (held-out test: ${res['best_test_metric_value'] ?? 'N/A'})',
        size: 16,
        trailing: ZButton(label: 'Open Models', style: ZButtonStyle.outline, height: 34, onPressed: () => context.read<AppState>().go(AppRoute.models)),
      ),
      const SizedBox(height: 8),
      for (final m in models)
        Container(
          margin: const EdgeInsets.only(bottom: 6),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(8), border: Border.all(color: z.border)),
          child: Row(children: [
            Expanded(
              child: Text('${m['model_name']} (${m['algorithm']})', style: TextStyle(color: z.text, fontWeight: FontWeight.w600)),
            ),
            Text('${m['metrics']?[metric] ?? ''}', style: TextStyle(color: z.textMuted, fontSize: 13)),
            if (m['model_id'] == res['best_model_id']) ...[
              const SizedBox(width: 8),
              const Pill('Selected', tone: Tone.success),
            ],
          ]),
        ),
    ]);
  }

  Widget _logsPanel(BuildContext context, Map<String, dynamic> logs) {
    final z = context.z;
    final trace = (logs['trace'] as List? ?? []).map((e) => e.toString()).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const SectionHeader('Execution Trace', size: 15),
      const SizedBox(height: 6),
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: z.surface2, borderRadius: BorderRadius.circular(8), border: Border.all(color: z.border)),
        child: SelectableText(
          trace.isEmpty ? 'No stages recorded yet.' : trace.join(' -> '),
          style: TextStyle(color: z.textSecondary, fontSize: 12.5, fontFamily: 'monospace'),
        ),
      ),
    ]);
  }
}
