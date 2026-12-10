import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/api_client.dart';
import '../core/app_state.dart';
import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import '../widgets/automl_workflow_panel.dart';
import '../widgets/common.dart';
import '../widgets/markdown_renderer.dart';
import '../widgets/mobile.dart';
import '../widgets/shell.dart';

class ExperimentsScreen extends StatefulWidget {
  const ExperimentsScreen({super.key});

  @override
  State<ExperimentsScreen> createState() => _ExperimentsScreenState();
}

class _ExperimentsScreenState extends State<ExperimentsScreen> {
  final _nameCtrl = TextEditingController();
  final _objCtrl = TextEditingController();
  final _correctionCtrl = TextEditingController();
  final Map<int, TextEditingController> _clarificationCtrls = {};

  String? _datasetId;
  DatasetRecommendations? _recs;
  List<MlExperiment> _experiments = [];
  MlExperiment? _selected;
  Map<String, dynamic>? _logs;
  bool _loading = true;
  bool _creating = false;
  bool _acting = false;
  bool _downloading = false;
  String? _error;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final s = context.read<AppState>();
      _datasetId = s.experimentDatasetId ?? s.currentDatasetId ?? (s.datasets.isNotEmpty ? s.datasets.first.id : null);
      _load(selectId: s.selectedExperimentId);
      if (_datasetId != null) _loadRecommendations(_datasetId!);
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

  Future<void> _loadRecommendations(String dsId) async {
    final s = context.read<AppState>();
    try {
      final recs = await s.api.getRecommendations(dsId);
      if (mounted && _datasetId == dsId) setState(() => _recs = recs);
    } on ApiException {
      if (mounted && _datasetId == dsId) setState(() => _recs = null);
    }
  }

  Future<void> _load({String? selectId}) async {
    final s = context.read<AppState>();
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (s.datasets.isEmpty) await s.refreshDatasets();
      _datasetId ??= s.experimentDatasetId ?? s.currentDatasetId ?? (s.datasets.isNotEmpty ? s.datasets.first.id : null);
      final paged = await s.api.listExperiments(page: 1, pageSize: 50);
      _experiments = paged.items;
      final targetId = selectId ?? _selected?.id ?? s.selectedExperimentId;
      if (targetId != null) {
        await _select(targetId, silent: true);
        if (!mounted) return;
        if (_selected?.id == targetId) return;
      }
      final pick = _experiments.firstOrNull;
      if (pick != null) {
        await _select(pick.id, silent: true);
      } else {
        _selected = null;
        _logs = null;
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
      _poll = Timer(const Duration(seconds: 3), () {
        if (mounted) _select(sel.id, silent: true);
      });
    }
  }

  Future<void> _createExperiment() async {
    final s = context.read<AppState>();
    final dsId = _datasetId;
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
      _nameCtrl.clear();
      _objCtrl.clear();
      if (!mounted) return;
      toast(context, 'AutoML experiment launched.');
      s.refreshOverviewSummaries();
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

  Future<void> _downloadArtifact(MlExperiment exp, String kind, String fallbackName) async {
    final s = context.read<AppState>();
    setState(() => _downloading = true);
    try {
      final file = kind == 'report_pdf'
          ? await s.api.downloadExperimentReportPdf(exp.id, fallbackName)
          : (kind == 'report_md'
              ? await s.api.downloadExperimentReportMd(exp.id, fallbackName)
              : await s.api.downloadExperimentArtifact(exp.id, kind, fallbackName));
      if (mounted) {
        final ext = fallbackName.contains('.') ? fallbackName.split('.').last : 'bin';
        await saveBytes(context, file.bytes, file.fileName, extensions: [ext]);
      }
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _viewMarkdownReport(MlExperiment exp) async {
    final s = context.read<AppState>();
    final base = exp.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');
    setState(() => _downloading = true);
    try {
      final file = await s.api.downloadExperimentReportMd(exp.id, '${base}_report.md');
      final md = utf8.decode(file.bytes, allowMalformed: true);
      if (!mounted) return;
      final z = context.z;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Row(
            children: [
              Expanded(child: Text('${exp.name} — Experiment Report', style: heading(18, color: z.text))),
              IconButton(onPressed: () => Navigator.pop(ctx), icon: const Icon(Icons.close_rounded)),
            ],
          ),
          content: SizedBox(
            width: 820,
            height: 540,
            child: SingleChildScrollView(child: MarkdownRenderer(md)),
          ),
          actions: [
            ZButton(
              label: 'Download .md',
              icon: Icons.download_rounded,
              style: ZButtonStyle.outline,
              height: 36,
              onPressed: () => saveBytes(ctx, file.bytes, file.fileName, extensions: const ['md']),
            ),
            ZButton(label: 'Close', height: 36, onPressed: () => Navigator.pop(ctx)),
          ],
        ),
      );
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _downloading = false);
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
      maxWidth: 1280,
      gap: 20,
      children: [
        _createCard(context, datasets),
        if (_loading)
          const LoadingBox(label: 'Loading AutoML experiments...')
        else if (_error != null)
          ErrorBanner(_error!, onRetry: _load)
        else if (_experiments.isEmpty)
          ZCard(
            child: EmptyState(
              icon: Icons.science_outlined,
              title: 'No experiments yet',
              message: 'Select a dataset above and describe what you want to predict or cluster. PipeMind handles planning, training, evaluation, and model export.',
            ),
          )
        else ...[
          _historyCard(context),
          if (_selected != null) _detailCard(context, _selected!, z),
        ],
      ],
    );

    return AppShell(
      breadcrumb: 'Machine Learning',
      title: 'AutoML Studio',
      actions: [
        ZButton(label: 'Refresh', style: ZButtonStyle.outline, icon: Icons.refresh_rounded, onPressed: _loading ? null : () => _load(selectId: _selected?.id)),
        ZButton(label: 'Models & Inference', style: ZButtonStyle.secondary, icon: Icons.model_training_outlined, onPressed: () => s.go(AppRoute.models)),
      ],
      mobile: MobileChrome(
        title: 'AutoML Studio',
        tabBar: true,
        actions: [
          MobileIconButton(icon: Icons.refresh_rounded, label: 'Refresh', onPressed: () => _load(selectId: _selected?.id)),
        ],
        body: content,
      ),
      child: content,
    );
  }

  Widget _createCard(BuildContext context, List<Dataset> datasets) {
    final z = context.z;
    final targets = _recs?.candidateTargets ?? const <TargetCandidate>[];
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const SectionHeader(
          'Launch AutoML experiment',
          subtitle: 'Multi-agent pipeline: assesses schema, proposes training plan, trains inside E2B sandbox, critiques, and exports the winning model.',
        ),
        const SizedBox(height: 16),
        if (datasets.isEmpty)
          Row(children: [
            Expanded(child: Text('Upload a structured dataset first to train a machine learning model.', style: TextStyle(color: z.textMuted))),
            ZButton(label: 'Upload dataset', onPressed: () => context.read<AppState>().go(AppRoute.upload)),
          ])
        else ...[
          Wrap(spacing: 16, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            ZSelect<String>(
              label: 'Dataset',
              width: 280,
              value: _datasetId ?? datasets.first.id,
              items: datasets.map((d) => d.id).toList(),
              itemLabel: (id) => datasets.where((d) => d.id == id).firstOrNull?.name ?? id,
              onChanged: (v) {
                setState(() {
                  _datasetId = v;
                  _recs = null;
                });
                _loadRecommendations(v);
              },
            ),
            SizedBox(
              width: 280,
              child: ZTextField(label: 'Experiment name', hint: 'e.g. Target Baseline v1', controller: _nameCtrl),
            ),
          ]),
          if (targets.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text('Suggested targets from dataset schema:', style: TextStyle(color: z.textMuted, fontSize: 12, fontWeight: FontWeight.w600)),
            const SizedBox(height: 6),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final t in targets.take(4))
                ActionChip(
                  avatar: Icon(Icons.auto_fix_high_outlined, size: 15, color: z.brand),
                  label: Text('${t.column} (${t.taskType} · ${t.recommendedMetric})'),
                  onPressed: () {
                    setState(() {
                      if (_nameCtrl.text.trim().isEmpty) {
                        _nameCtrl.text = 'Predict ${t.column}';
                      }
                      _objCtrl.text =
                          'Train a ${t.taskType} model targeting column "${t.column}" optimizing ${t.recommendedMetric}.';
                    });
                  },
                ),
            ]),
          ],
          const SizedBox(height: 12),
          ZTextField(
            label: 'ML objective',
            hint: 'Describe target column, task type (classification, regression, clustering), and primary metric...',
            controller: _objCtrl,
            maxLines: 2,
            height: 70,
          ),
          const SizedBox(height: 14),
          Align(alignment: Alignment.centerLeft, child: ZButton(
              label: 'Launch AutoML experiment',
              icon: Icons.play_arrow_rounded,
              loading: _creating,
              onPressed: _creating ? null : _createExperiment,
          )),
        ],
      ]),
    );
  }

  Widget _historyCard(BuildContext context) {
    final z = context.z;
    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader('Experiment history', subtitle: '${_experiments.length} run(s)', size: 16),
        const SizedBox(height: 12),
        for (final exp in _experiments)
          InkWell(
            onTap: () => _select(exp.id),
            borderRadius: BorderRadius.circular(ZRadii.md),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: _selected?.id == exp.id ? z.brandSoft : z.surface2,
                borderRadius: BorderRadius.circular(ZRadii.md),
                border: Border.all(color: _selected?.id == exp.id ? z.brand : z.border),
              ),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(exp.name, style: TextStyle(color: z.text, fontWeight: FontWeight.w600, fontSize: 14)),
                    const SizedBox(height: 2),
                    Text(
                      '${exp.taskType ?? 'Detecting task'} · ${exp.targetColumn ?? 'Target pending'} · ${fmtRelative(exp.createdAt)}',
                      style: TextStyle(color: z.textMuted, fontSize: 12.5),
                    ),
                  ]),
                ),
                if (exp.currentNode != null && !exp.isTerminal)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Tag(exp.currentNode!),
                  ),
                Pill(exp.status, tone: _statusTone(exp.status)),
              ]),
            ),
          ),
      ]),
    );
  }

  Widget _detailCard(BuildContext context, MlExperiment exp, ZColors z) {
    final workflow = resolveWorkflowSnapshot(exp, _logs);
    final sidebar = WorkflowProgressSidebar(workflow: workflow, experimentStatus: exp.status);
    final mainPanel = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LiveExecutionActivityCard(experiment: exp, workflow: workflow),
        if (exp.errorMessage != null) ...[
          const SizedBox(height: 14),
          ErrorBanner(exp.errorMessage!),
        ],
        if (exp.isWaitingApproval) ...[
          const SizedBox(height: 16),
          _approvalPanel(context, exp.pendingInterrupt!),
        ],
        if (exp.results != null) ...[
          const SizedBox(height: 16),
          _resultsPanel(context, exp.results!),
        ],
        const SizedBox(height: 16),
        ReportsAndArtifactsSection(
          experiment: exp,
          workflow: workflow,
          downloading: _downloading,
          onDownloadKind: (kind, fallbackName) => _downloadArtifact(exp, kind, fallbackName),
          onViewMarkdown: () => _viewMarkdownReport(exp),
        ),
        const SizedBox(height: 16),
        TechnicalDetailsSection(
          experiment: exp,
          workflow: workflow,
          logs: _logs,
        ),
      ],
    );

    return ZCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SectionHeader(
          exp.name,
          subtitle: 'Thread: ${exp.threadId} · ${exp.objective}',
          trailing: Wrap(spacing: 8, runSpacing: 8, children: [
            Pill(exp.status, tone: _statusTone(exp.status)),
            if (!exp.isTerminal)
              ZButton(label: 'Cancel', style: ZButtonStyle.danger, height: 34, loading: _acting, onPressed: _acting ? null : _cancel),
            if (exp.status == 'Completed' || exp.status == 'Failed')
              ZButton(
                label: 'ML Execution Report',
                icon: Icons.assignment_outlined,
                style: ZButtonStyle.outline,
                height: 34,
                onPressed: () async {
                  final s = context.read<AppState>();
                  try {
                    final rep = await s.api.ensureExperimentMlReport(exp.id);
                    if (mounted) s.openMlReports(reportId: rep.id);
                  } on ApiException catch (e) {
                    if (mounted) toast(context, e.message, error: true);
                  }
                },
              ),
            if (exp.status == 'Failed')
              ZButton(label: 'Retry failed stage', style: ZButtonStyle.outline, height: 34, loading: _acting, onPressed: _acting ? null : _resumeFailed),
          ]),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 920) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  sidebar,
                  const SizedBox(height: 16),
                  mainPanel,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 320, child: sidebar),
                const SizedBox(width: 18),
                Expanded(child: mainPanel),
              ],
            );
          },
        ),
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
        decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(ZRadii.md), border: Border.all(color: z.warnFg.withValues(alpha: 0.4))),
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
        decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(ZRadii.md), border: Border.all(color: z.warnFg.withValues(alpha: 0.4))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Approve Task & Target Assessment', style: heading(15, color: z.warnFg)),
          const SizedBox(height: 8),
          Text('Objective: ${interrupt['objective'] ?? ''}'),
          Text('Task type: ${interrupt['task_type'] ?? ''} · Target column: ${interrupt['target_column'] ?? ''}'),
          if (interrupt['target_source'] != null) Text('Target source: ${interrupt['target_source']}'),
          const SizedBox(height: 10),
          ZTextField(label: 'Optional correction (only if declining)', controller: _correctionCtrl, hint: 'e.g. Use column target_b instead'),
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
        decoration: BoxDecoration(color: z.warnBg, borderRadius: BorderRadius.circular(ZRadii.md), border: Border.all(color: z.warnFg.withValues(alpha: 0.4))),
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

    final fr = interrupt['final_result'] is Map ? Map<String, dynamic>.from(interrupt['final_result'] as Map) : <String, dynamic>{};
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: z.brandSoft, borderRadius: BorderRadius.circular(ZRadii.md), border: Border.all(color: z.brand)),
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
    final models = (res['models'] as List? ?? []).whereType<Map>().toList();
    final metric = res['primary_metric']?.toString() ?? 'score';
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionHeader(
        'Model leaderboard',
        subtitle: 'Best: ${res['best_model_name']} · $metric = ${res['best_metric_value']} (held-out test: ${res['best_test_metric_value'] ?? 'N/A'})',
        size: 16,
        trailing: ZButton(label: 'Open Models', style: ZButtonStyle.outline, height: 34, onPressed: () => context.read<AppState>().go(AppRoute.models)),
      ),
      const SizedBox(height: 10),
      ZTable(
        minWidth: 520,
        columns: ['Candidate model', 'Algorithm', metric, 'Status'],
        numericColumns: const {2},
        rows: [
          for (final m in models)
            [
              Text('${m['model_name']}', style: cellText(context, strong: true)),
              Tag('${m['algorithm']}'),
              Text('${m['metrics']?[metric] ?? '—'}', style: cellText(context)),
              if (m['model_id'] == res['best_model_id'])
                const Pill('Selected', tone: Tone.success)
              else
                const Pill('Candidate', tone: Tone.neutral),
            ],
        ],
      ),
    ]);
  }
}
