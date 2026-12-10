import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/theme.dart';
import '../models/models.dart';
import 'common.dart';

/// Builds a truthful 7-stage [WorkflowSnapshot] from [MlExperiment] and optional [logs],
/// falling back cleanly when legacy experiments lack a backend `workflow` payload.
WorkflowSnapshot resolveWorkflowSnapshot(MlExperiment exp, Map<String, dynamic>? logs) {
  final logWorkflow = logs?['workflow'];
  if (exp.workflow != null && exp.workflow!.stages.isNotEmpty) {
    return exp.workflow!;
  }
  if (logWorkflow is Map) {
    final parsed = WorkflowSnapshot.fromJson(
      logWorkflow.map((k, v) => MapEntry(k.toString(), v)),
      fallbackArtifacts: exp.artifacts,
    );
    if (parsed.stages.isNotEmpty) return parsed;
  }

  final trace = (logs?['trace'] as List? ?? const []).map((e) => e.toString()).toList();
  final normTrace = trace.map((t) => t.contains(':') ? t.split(':').first : t).toSet();
  final cur = (exp.currentNode ?? '').toLowerCase();
  final status = exp.status;
  final pendingKind = exp.pendingInterrupt?['kind']?.toString();
  final pendingStage = switch (pendingKind) {
    'assessment_approval' => 'assessment_approval',
    'clarification' => exp.pendingInterrupt?['stage'] == 'planning' ? 'planning' : 'assessment_approval',
    'optimization_approval' => 'critic_optimization',
    'final_approval' => 'final_evaluation',
    _ => null,
  };

  final completedMap = <String, bool>{
    'dataset_profiling': normTrace.contains('data_profiling') || status == 'Completed',
    'assessment_approval': trace.contains('human_approval:approved') || normTrace.contains('target_profiling') || status == 'Completed',
    'planning': normTrace.contains('plan_validation') && (normTrace.contains('baseline_execution') || status == 'Completed'),
    'model_execution': normTrace.contains('baseline_execution') && (normTrace.contains('rule_validation') || normTrace.contains('critic') || status == 'Completed'),
    'critic_optimization': normTrace.contains('final_result') || exp.results != null || status == 'Completed',
    'final_evaluation': trace.contains('final_user_approval:approved') || normTrace.contains('reporting') || status == 'Completed',
    'reports_artifacts': status == 'Completed' || normTrace.contains('registry'),
  };
  if (pendingStage != null) {
    completedMap[pendingStage] = false;
  }

  String activeStageId() {
    if (pendingStage != null) return pendingStage;
    if (status == 'Completed') return 'reports_artifacts';
    if (const {'load_dataset', 'data_cleaning', 'data_profiling'}.contains(cur)) return 'dataset_profiling';
    if (const {'assessment', 'human_clarification', 'human_approval'}.contains(cur)) return 'assessment_approval';
    if (const {'target_profiling', 'planning_phase1', 'planning_clarification', 'planning_phase2', 'plan_builder', 'plan_validation'}.contains(cur)) return 'planning';
    if (cur == 'baseline_execution') return 'model_execution';
    if (const {
      'rule_validation',
      'critic',
      'revision_planning',
      'revision_execution',
      'select_best_version',
      'optimization_assessment',
      'user_optimization_approval',
      'optimization_planning',
      'candidate_generation',
      'optimization_execution',
      'candidate_comparison',
    }.contains(cur)) {
      return 'critic_optimization';
    }
    if (const {'final_result', 'final_user_approval'}.contains(cur)) return 'final_evaluation';
    if (const {'reporting', 'registry'}.contains(cur)) return 'reports_artifacts';
    if (status == 'Assessing') return 'dataset_profiling';
    if (status == 'Planning') return 'planning';
    if (status == 'Executing') return 'model_execution';
    if (status == 'Evaluating') return 'critic_optimization';
    return 'dataset_profiling';
  }

  final activeId = activeStageId();
  const defs = [
    ('dataset_profiling', 1, 'Dataset Profiling', 'Data Profiler', 'Validate dataset schema, clean duplicates, and compute column statistics.'),
    ('assessment_approval', 2, 'Assessment & Target Approval', 'Assessment Agent', 'Identify ML task type, target variable, and obtain user confirmation.'),
    ('planning', 3, 'Planning', 'Planning Agent', 'Profile target variable, select candidate models, preprocessing, and split strategy.'),
    ('model_execution', 4, 'Model Execution', 'Execution Agent', 'Train and validate candidate models inside the isolated sandbox.'),
    ('critic_optimization', 5, 'Critic & Optimization', 'Critic & Optimization', 'Audit execution validity, review revisions, and run approved hyperparameter optimization.'),
    ('final_evaluation', 6, 'Final Evaluation', 'Final Evaluator', 'Evaluate the selected winning model once on the held-out test set.'),
    ('reports_artifacts', 7, 'Reports & Artifacts', 'Reporting Agent', 'Export the final model bundle, generate Markdown & PDF reports, and register artifacts.'),
  ];

  final stages = <WorkflowStageInfo>[];
  for (final d in defs) {
    final sid = d.$1;
    final st = switch (status) {
      'Failed' when sid == activeId => 'failed',
      'Cancelled' when sid == activeId => 'cancelled',
      _ when pendingStage == sid => 'waiting_approval',
      _ when completedMap[sid] == true => 'completed',
      _ when !exp.isTerminal && sid == activeId => 'running',
      _ => 'pending',
    };
    stages.add(WorkflowStageInfo(
      id: sid,
      order: d.$2,
      name: d.$3,
      agent: d.$4,
      status: st,
      description: st == 'failed' && exp.errorMessage != null ? exp.errorMessage! : d.$5,
      error: st == 'failed' ? exp.errorMessage : null,
    ));
  }

  final activeMeta = defs.firstWhere((d) => d.$1 == activeId, orElse: () => defs.first);
  final activity = switch (status) {
    'Completed' => 'AutoML workflow completed. Final model and reports are ready.',
    'Failed' => exp.errorMessage ?? 'Workflow failed during ${activeMeta.$3}.',
    'Cancelled' => 'Experiment cancelled by user.',
    'AwaitingApproval' => 'Waiting for user input in ${activeMeta.$3}.',
    _ => _defaultActivityForStage(activeId, cur),
  };

  final rep = exp.report ?? const <String, dynamic>{};
  final reportState = rep['pdf_exists'] == true
      ? 'pdf_generated'
      : (rep['markdown_exists'] == true && rep['pdf_status'] == 'failed'
          ? 'pdf_failed'
          : (rep['markdown_exists'] == true ? 'markdown_only' : 'none'));

  return WorkflowSnapshot(
    stages: stages,
    currentStageId: activeId,
    currentStageName: activeMeta.$3,
    currentNode: exp.currentNode,
    currentAgent: activeMeta.$4,
    activityMessage: activity,
    waitingForInput: exp.isWaitingApproval,
    userActionRequired: exp.isWaitingApproval ? 'User approval or clarification required' : null,
    criticVerdict: exp.results?['critic_verdict']?.toString(),
    reportState: reportState,
    artifacts: exp.artifacts,
  );
}

String _defaultActivityForStage(String stageId, String currentNode) {
  switch (currentNode) {
    case 'load_dataset':
    case 'data_cleaning':
    case 'data_profiling':
      return 'Profiling the uploaded dataset.';
    case 'assessment':
      return 'Identifying the target variable.';
    case 'target_profiling':
    case 'planning_phase1':
    case 'planning_phase2':
    case 'plan_builder':
    case 'plan_validation':
      return 'Preparing the experiment plan.';
    case 'baseline_execution':
      return 'Training candidate models.';
    case 'rule_validation':
    case 'critic':
    case 'revision_planning':
    case 'revision_execution':
      return 'Reviewing experiment results.';
    case 'optimization_assessment':
    case 'optimization_planning':
    case 'candidate_generation':
    case 'optimization_execution':
    case 'candidate_comparison':
      return 'Running approved optimization.';
    case 'final_result':
      return 'Evaluating the final model.';
    case 'reporting':
    case 'registry':
      return 'Generating the experiment report.';
  }
  return switch (stageId) {
    'dataset_profiling' => 'Profiling the uploaded dataset.',
    'assessment_approval' => 'Identifying the target variable.',
    'planning' => 'Preparing the experiment plan.',
    'model_execution' => 'Training candidate models.',
    'critic_optimization' => 'Reviewing experiment results.',
    'final_evaluation' => 'Evaluating the final model.',
    'reports_artifacts' => 'Generating the experiment report.',
    _ => 'Initializing AutoML workflow.',
  };
}

String formatDurationMs(int? ms) {
  if (ms == null) return '';
  if (ms < 1000) return '${ms}ms';
  final secs = ms / 1000.0;
  if (secs < 60) return '${secs.toStringAsFixed(1)}s';
  final mins = ms ~/ 60000;
  final rem = ((ms % 60000) / 1000).round();
  return '${mins}m ${rem}s';
}

/// Vertical 7-stage workflow progress sidebar / panel.
class WorkflowProgressSidebar extends StatelessWidget {
  const WorkflowProgressSidebar({
    super.key,
    required this.workflow,
    required this.experimentStatus,
  });

  final WorkflowSnapshot workflow;
  final String experimentStatus;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final completedCount = workflow.stages.where((s) => s.status == 'completed').length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: z.surface2,
        borderRadius: BorderRadius.circular(ZRadii.md),
        border: Border.all(color: z.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('Workflow stages', style: heading(15, color: z.text)),
              ),
              Tag('$completedCount/${workflow.stages.length} done'),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Live execution pipeline state',
            style: TextStyle(color: z.textMuted, fontSize: 12),
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < workflow.stages.length; i++)
            _StageRow(
              stage: workflow.stages[i],
              isLast: i == workflow.stages.length - 1,
            ),
        ],
      ),
    );
  }
}

class _StageRow extends StatelessWidget {
  const _StageRow({required this.stage, required this.isLast});

  final WorkflowStageInfo stage;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final (Color bg, Color border, Color fg, String stateLabel) = switch (stage.status) {
      'completed' => (z.surface, z.border, z.successFg, 'Completed'),
      'running' => (z.brandSoft, z.brand, z.brand, 'Running'),
      'waiting_approval' => (z.warnBg, z.warnFg.withValues(alpha: 0.65), z.warnFg, 'Needs approval'),
      'failed' => (z.errorBg, z.errorFg.withValues(alpha: 0.65), z.errorFg, 'Failed'),
      'cancelled' => (z.surface, z.errorFg.withValues(alpha: 0.45), z.errorFg, 'Cancelled'),
      _ => (z.surface.withValues(alpha: 0.6), z.border.withValues(alpha: 0.7), z.textMuted, 'Pending'),
    };

    final isActive = stage.status == 'running' || stage.status == 'waiting_approval';
    final dur = formatDurationMs(stage.durationMs);

    Widget statusIcon() {
      switch (stage.status) {
        case 'completed':
          return Icon(Icons.check_circle_rounded, size: 18, color: z.successFg);
        case 'running':
          return SizedBox(
            width: 17,
            height: 17,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: z.brand),
          );
        case 'waiting_approval':
          return Icon(Icons.pending_actions_rounded, size: 18, color: z.warnFg);
        case 'failed':
          return Icon(Icons.error_rounded, size: 18, color: z.errorFg);
        case 'cancelled':
          return Icon(Icons.cancel_rounded, size: 18, color: z.errorFg);
        default:
          return Icon(Icons.radio_button_unchecked_rounded, size: 18, color: z.textFaint);
      }
    }

    return Padding(
      padding: EdgeInsets.only(bottom: isLast ? 0 : 8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(ZRadii.md),
          border: Border.all(color: border, width: isActive ? 1.5 : 1),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 1),
              child: statusIcon(),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${stage.order}. ${stage.name}',
                          style: TextStyle(
                            color: stage.status == 'pending' ? z.textMuted : z.text,
                            fontWeight: isActive || stage.status == 'completed' ? FontWeight.w700 : FontWeight.w600,
                            fontSize: 13,
                          ),
                        ),
                      ),
                      if (dur.isNotEmpty)
                        Text(
                          dur,
                          style: TextStyle(color: z.textMuted, fontSize: 11, fontFamily: 'monospace'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Text(
                        stateLabel,
                        style: TextStyle(color: fg, fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '· ${stage.agent}',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: z.textFaint, fontSize: 11.5),
                        ),
                      ),
                    ],
                  ),
                  if (stage.description.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      stage.description,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: stage.status == 'failed' ? z.errorFg : z.textMuted,
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Live activity banner showing what PipeMind and the active agent are doing right now.
class LiveExecutionActivityCard extends StatelessWidget {
  const LiveExecutionActivityCard({
    super.key,
    required this.experiment,
    required this.workflow,
  });

  final MlExperiment experiment;
  final WorkflowSnapshot workflow;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final status = experiment.status;
    final (Color bg, Color border, Color fg, IconData icon) = switch (status) {
      'Completed' => (z.successBg, z.successFg.withValues(alpha: 0.35), z.successFg, Icons.verified_rounded),
      'Failed' => (z.errorBg, z.errorFg.withValues(alpha: 0.4), z.errorFg, Icons.error_outline_rounded),
      'Cancelled' => (z.surface2, z.errorFg.withValues(alpha: 0.35), z.errorFg, Icons.cancel_outlined),
      'AwaitingApproval' => (z.warnBg, z.warnFg.withValues(alpha: 0.45), z.warnFg, Icons.pending_actions_rounded),
      _ => (z.brandSoft, z.brand.withValues(alpha: 0.5), z.brand, Icons.psychology_outlined),
    };

    final prog = workflow.experimentProgress;
    final totalModels = prog['total_models'];
    final completedModels = prog['completed_models'];
    final failedModels = prog['failed_models'];
    final currentModel = prog['current_model']?.toString();
    final planVersion = prog['plan_version'];
    final mode = prog['mode']?.toString();

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(ZRadii.md),
        border: Border.all(color: border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (experiment.isActive)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: fg)),
                )
              else
                Icon(icon, size: 20, color: fg),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          workflow.currentStageName ?? status,
                          style: TextStyle(color: z.text, fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        if (workflow.currentAgent != null && workflow.currentAgent!.isNotEmpty)
                          Tag(workflow.currentAgent!),
                        if (workflow.waitingForInput || experiment.isWaitingApproval)
                          const Pill('User input required', tone: Tone.warn),
                        if (workflow.criticVerdict != null)
                          Pill(
                            'Critic: ${workflow.criticVerdict}',
                            tone: workflow.criticVerdict == 'accept' ? Tone.success : Tone.warn,
                          ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      workflow.activityMessage ?? 'Preparing workflow execution...',
                      style: TextStyle(color: z.textSecondary, fontSize: 13.5, height: 1.4),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (totalModels != null || planVersion != null || currentModel != null) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (planVersion != null) Tag('Plan v$planVersion'),
                if (mode != null && mode.isNotEmpty) Tag('Mode: $mode'),
                if (totalModels != null)
                  Tag('Models: ${completedModels ?? 0}/$totalModels succeeded${(failedModels is int && failedModels > 0) ? ' · $failedModels failed' : ''}'),
                if (currentModel != null && currentModel.isNotEmpty) Tag('Active model: $currentModel'),
                if (experiment.taskType != null) Tag('Task: ${experiment.taskType}'),
                if (experiment.targetColumn != null) Tag('Target: ${experiment.targetColumn}'),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Stage 7: Reports & Artifacts panel showing genuine artifact files and explicit report states.
class ReportsAndArtifactsSection extends StatelessWidget {
  const ReportsAndArtifactsSection({
    super.key,
    required this.experiment,
    required this.workflow,
    required this.downloading,
    required this.onDownloadKind,
    required this.onViewMarkdown,
  });

  final MlExperiment experiment;
  final WorkflowSnapshot workflow;
  final bool downloading;
  final void Function(String kind, String fallbackFileName) onDownloadKind;
  final VoidCallback onViewMarkdown;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final artifacts = _effectiveArtifacts(experiment, workflow);
    final rep = experiment.report ?? const <String, dynamic>{};
    final reportState = workflow.reportState;
    final hasMd = artifacts.any((a) => a.kind == 'report_md');
    final hasPdf = artifacts.any((a) => a.kind == 'report_pdf');

    final (String bannerMsg, Tone bannerTone) = switch (reportState) {
      'in_progress' => ('Report generation is in progress...', Tone.info),
      'pdf_generated' => ('Professional PDF report and Markdown report were generated successfully.', Tone.success),
      'pdf_failed' => (
          'Markdown report is available, but PDF generation failed: ${rep['pdf_error'] ?? rep['error'] ?? 'renderer error'}.',
          Tone.warn,
        ),
      'markdown_only' => ('Markdown report is available. PDF report has not been generated.', Tone.warn),
      'failed' => ('Report generation failed: ${rep['error'] ?? 'no report artifacts were produced.'}', Tone.error),
      _ => (
          experiment.status == 'Completed'
              ? 'No report artifacts are available for this experiment.'
              : 'Reports and exported artifacts will appear here after Final Evaluation and approval complete.',
          Tone.neutral,
        ),
    };

    final safeBase = experiment.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: z.surface2,
        borderRadius: BorderRadius.circular(ZRadii.md),
        border: Border.all(color: z.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionHeader(
            'Reports & Artifacts',
            subtitle: 'Generated reports, trained model bundle, evaluation metrics, and reproducibility manifest',
            size: 15,
            trailing: Pill(
              switch (reportState) {
                'in_progress' => 'Generating',
                'pdf_generated' => 'PDF ready',
                'pdf_failed' => 'PDF failed',
                'markdown_only' => 'Markdown only',
                'failed' => 'Failed',
                _ => 'Not available',
              },
              tone: switch (reportState) {
                'in_progress' => Tone.info,
                'pdf_generated' => Tone.success,
                'pdf_failed' || 'markdown_only' => Tone.warn,
                'failed' => Tone.error,
                _ => Tone.neutral,
              },
            ),
          ),
          const SizedBox(height: 10),
          ErrorBanner(bannerMsg, tone: bannerTone),
          if (artifacts.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final art in artifacts)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: z.surface,
                  borderRadius: BorderRadius.circular(ZRadii.md),
                  border: Border.all(color: z.border),
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Icon(_iconForArtifact(art.kind), size: 20, color: z.brand),
                    SizedBox(
                      width: 280,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(art.name, style: TextStyle(color: z.text, fontWeight: FontWeight.w600, fontSize: 13.5)),
                          const SizedBox(height: 2),
                          Text(
                            [
                              art.fileType,
                              if (art.sizeBytes != null) fmtBytes(art.sizeBytes!),
                              if (art.createdAt != null) fmtDateTime(art.createdAt),
                            ].join(' · '),
                            style: TextStyle(color: z.textMuted, fontSize: 12),
                          ),
                          if (art.sha256 != null && art.sha256!.isNotEmpty)
                            Text(
                              'SHA-256: ${art.sha256!.substring(0, art.sha256!.length.clamp(0, 16))}…',
                              style: TextStyle(color: z.textFaint, fontSize: 11, fontFamily: 'monospace'),
                            ),
                        ],
                      ),
                    ),
                    Pill(
                      art.status == 'fallback' ? 'Fallback PDF' : 'Available',
                      tone: art.status == 'fallback' ? Tone.info : Tone.success,
                    ),
                    if (art.kind == 'report_md')
                      ZButton(
                        label: 'View',
                        icon: Icons.visibility_outlined,
                        style: ZButtonStyle.outline,
                        height: 34,
                        loading: downloading,
                        onPressed: downloading ? null : onViewMarkdown,
                      ),
                    if (art.downloadKind != null)
                      ZButton(
                        label: 'Download',
                        icon: Icons.download_rounded,
                        style: art.kind == 'report_pdf' ? ZButtonStyle.primary : ZButtonStyle.secondary,
                        height: 34,
                        loading: downloading,
                        onPressed: downloading
                            ? null
                            : () => onDownloadKind(
                                  art.downloadKind!,
                                  _fallbackFilename(safeBase, art.kind),
                                ),
                      ),
                  ],
                ),
              ),
          ] else if (hasMd && !hasPdf) ...[
            const SizedBox(height: 8),
          ],
        ],
      ),
    );
  }

  List<ExperimentArtifactInfo> _effectiveArtifacts(MlExperiment exp, WorkflowSnapshot wf) {
    if (wf.artifacts.isNotEmpty) return wf.artifacts;
    if (exp.artifacts.isNotEmpty) return exp.artifacts;
    final out = <ExperimentArtifactInfo>[];
    final rep = exp.report;
    if (rep != null) {
      if (rep['markdown_exists'] == true || (rep['markdown_path']?.toString().isNotEmpty == true && rep['markdown_status'] != 'failed')) {
        out.add(ExperimentArtifactInfo(
          kind: 'report_md',
          name: 'Experiment Markdown Report',
          fileType: 'Markdown (.md)',
          status: 'available',
          createdAt: rep['created_at'] != null ? DateTime.tryParse(rep['created_at'].toString())?.toLocal() : exp.completedAt,
          downloadKind: 'report_md',
        ));
      }
      if (rep['pdf_exists'] == true || (rep['pdf_path']?.toString().isNotEmpty == true && rep['pdf_status'] != 'failed')) {
        out.add(ExperimentArtifactInfo(
          kind: 'report_pdf',
          name: 'Professional PDF Report',
          fileType: 'PDF (.pdf)',
          status: rep['pdf_status']?.toString() ?? 'generated',
          createdAt: rep['created_at'] != null ? DateTime.tryParse(rep['created_at'].toString())?.toLocal() : exp.completedAt,
          downloadKind: 'report_pdf',
        ));
      }
    }
    return out;
  }

  IconData _iconForArtifact(String kind) => switch (kind) {
        'report_pdf' => Icons.picture_as_pdf_outlined,
        'report_md' => Icons.description_outlined,
        'model' => Icons.model_training_outlined,
        'results' => Icons.analytics_outlined,
        'manifest' => Icons.verified_user_outlined,
        _ => Icons.insert_drive_file_outlined,
      };

  String _fallbackFilename(String base, String kind) => switch (kind) {
        'report_pdf' => '${base}_report.pdf',
        'report_md' => '${base}_report.md',
        'model' => '${base}_final_model_bundle.zip',
        'results' => '${base}_results.json',
        'manifest' => '${base}_manifest.json',
        _ => '${base}_$kind',
      };
}

/// Collapsible technical execution details (node events, trace, run IDs, structured errors).
class TechnicalDetailsSection extends StatelessWidget {
  const TechnicalDetailsSection({
    super.key,
    required this.experiment,
    required this.workflow,
    required this.logs,
  });

  final MlExperiment experiment;
  final WorkflowSnapshot workflow;
  final Map<String, dynamic>? logs;

  @override
  Widget build(BuildContext context) {
    final z = context.z;
    final trace = (logs?['trace'] as List? ?? const []).map((e) => e.toString()).toList();
    final errors = (logs?['errors'] as List? ?? const []).map((e) => e.toString()).toList();
    final workflowError = logs?['workflow_error'];
    final nodeEvents = (logs?['node_events'] as List? ?? const []).whereType<Map>().toList();

    return Container(
      decoration: BoxDecoration(
        color: z.surface2,
        borderRadius: BorderRadius.circular(ZRadii.md),
        border: Border.all(color: z.border),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          title: Text('Technical execution details', style: heading(14, color: z.text)),
          subtitle: Text(
            'Thread ${experiment.threadId}${workflow.currentNode != null ? ' · Node: ${workflow.currentNode}' : ''}',
            style: TextStyle(color: z.textMuted, fontSize: 12),
          ),
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                Tag('Thread: ${experiment.threadId}'),
                if (experiment.pythonExperimentId != null) Tag('Exp ID: ${experiment.pythonExperimentId}'),
                if (experiment.pythonRunId != null) Tag('Run ID: ${experiment.pythonRunId}'),
                if (experiment.currentNode != null) Tag('Current node: ${experiment.currentNode}'),
                if (experiment.startedAt != null) Tag('Started: ${fmtDateTime(experiment.startedAt)}'),
                if (experiment.completedAt != null) Tag('Finished: ${fmtDateTime(experiment.completedAt)}'),
              ],
            ),
            if (nodeEvents.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('Node timeline', style: TextStyle(color: z.text, fontWeight: FontWeight.w600, fontSize: 12.5)),
              const SizedBox(height: 6),
              for (final ev in nodeEvents)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${ev['node']} (${ev['status']})',
                          style: TextStyle(color: z.textSecondary, fontSize: 12, fontFamily: 'monospace'),
                        ),
                      ),
                      if (ev['duration_s'] != null)
                        Text(
                          '${ev['duration_s']}s',
                          style: TextStyle(color: z.textMuted, fontSize: 11.5, fontFamily: 'monospace'),
                        ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 10),
            Text('Ordered node trace', style: TextStyle(color: z.text, fontWeight: FontWeight.w600, fontSize: 12.5)),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: z.surface,
                borderRadius: BorderRadius.circular(ZRadii.sm),
                border: Border.all(color: z.border),
              ),
              child: SelectableText(
                trace.isEmpty ? 'No stages recorded yet.' : trace.join(' → '),
                style: TextStyle(color: z.textSecondary, fontSize: 12, fontFamily: 'monospace'),
              ),
            ),
            if (workflowError != null || errors.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text('Recorded errors', style: TextStyle(color: z.errorFg, fontWeight: FontWeight.w600, fontSize: 12.5)),
              const SizedBox(height: 6),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: z.errorBg,
                  borderRadius: BorderRadius.circular(ZRadii.sm),
                  border: Border.all(color: z.errorFg.withValues(alpha: 0.35)),
                ),
                child: SelectableText(
                  [
                    if (workflowError is Map && workflowError['message'] != null)
                      '[${workflowError['error_code'] ?? 'ERROR'}] ${workflowError['message']}'
                    else if (workflowError != null)
                      workflowError.toString(),
                    ...errors,
                  ].join('\n'),
                  style: TextStyle(color: z.errorFg, fontSize: 12, fontFamily: 'monospace'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
