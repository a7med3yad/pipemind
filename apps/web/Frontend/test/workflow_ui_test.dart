import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:project_de_finale_desktop_app/core/app_state.dart';
import 'package:project_de_finale_desktop_app/core/theme.dart';
import 'package:project_de_finale_desktop_app/models/models.dart';
import 'package:project_de_finale_desktop_app/screens/experiments_screen.dart';
import 'package:project_de_finale_desktop_app/widgets/automl_workflow_panel.dart';

void main() {
  setUp(() => useGoogleFonts = false);

  Future<void> pumpWorkflowScreen(WidgetTester tester, Map<String, dynamic> experimentJson) async {
    tester.view.physicalSize = const Size(1440, 960);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({
      'token': 'jwt-token',
      'tokenExpiresAt': DateTime.now().add(const Duration(hours: 1)).toIso8601String(),
      'user': jsonEncode({'id': 'u1', 'email': 'u@example.com', 'displayName': 'Dr. Rivera'}),
    });
    final prefs = await SharedPreferences.getInstance();
    final client = MockClient((req) async {
      final p = req.url.path;
      http.Response jsonResp(Object body, [int code = 200]) =>
          http.Response(jsonEncode(body), code, headers: {'content-type': 'application/json'});

      if (p == '/api/v1/auth/me') {
        return jsonResp({'id': 'u1', 'email': 'u@example.com', 'displayName': 'Dr. Rivera'});
      }
      if (p == '/api/v1/datasets') {
        return jsonResp({
          'items': [
            {
              'id': 'd1',
              'name': 'Iris Dataset',
              'originalFileName': 'Iris.csv',
              'fileFormat': 'csv',
              'fileSizeBytes': 4096,
              'status': 'Ready',
            }
          ],
          'page': 1,
          'pageSize': 100,
          'totalCount': 1,
          'hasNext': false,
        });
      }
      if (p == '/api/v1/datasets/d1/recommendations') {
        return jsonResp({'row_count': 150, 'column_count': 6, 'suggested_defaults': {}, 'candidate_targets': [], 'recommended_operations': []});
      }
      if (p == '/api/v1/experiments') {
        return jsonResp({
          'items': [experimentJson],
          'page': 1,
          'pageSize': 50,
          'totalCount': 1,
          'hasNext': false,
        });
      }
      if (p == '/api/v1/experiments/${experimentJson['id']}') {
        return jsonResp(experimentJson);
      }
      if (p == '/api/v1/experiments/${experimentJson['id']}/logs') {
        return jsonResp({
          'thread_id': experimentJson['threadId'],
          'trace': ['load_dataset', 'data_profiling', 'assessment'],
          'errors': [],
        });
      }
      return jsonResp({}, 404);
    });

    final state = AppState(prefs, httpClient: client);
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(
          theme: AppTheme.light,
          home: const ExperimentsScreen(),
        ),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('renders 7 workflow stages, approval gate, and partial PDF failure clearly', (tester) async {
    await pumpWorkflowScreen(tester, {
      'id': 'exp-1',
      'datasetId': 'd1',
      'name': 'Iris Classification',
      'objective': 'Predict Species',
      'status': 'Completed',
      'threadId': 'thr-1',
      'currentNode': 'registry',
      'taskType': 'classification',
      'targetColumn': 'Species',
      'primaryMetric': 'f1',
      'report': {
        'status': 'partial',
        'markdown_exists': true,
        'pdf_exists': false,
        'pdf_status': 'failed',
        'pdf_error': 'ReportLab font error',
      },
      'workflow': {
        'current_stage_id': 'reports_artifacts',
        'current_stage_name': 'Reports & Artifacts',
        'current_node': 'registry',
        'current_agent': 'Reporting Agent',
        'activity_message': 'Markdown report is ready; PDF generation failed.',
        'waiting_for_input': false,
        'critic_verdict': 'accept',
        'report_state': 'pdf_failed',
        'stages': [
          {'id': 'dataset_profiling', 'order': 1, 'name': 'Dataset Profiling', 'agent': 'Data Profiler', 'status': 'completed', 'description': 'Done', 'duration_ms': 320},
          {'id': 'assessment_approval', 'order': 2, 'name': 'Assessment & Target Approval', 'agent': 'Assessment Agent', 'status': 'completed', 'description': 'Approved', 'duration_ms': 950},
          {'id': 'planning', 'order': 3, 'name': 'Planning', 'agent': 'Planning Agent', 'status': 'completed', 'description': 'Planned', 'duration_ms': 1100},
          {'id': 'model_execution', 'order': 4, 'name': 'Model Execution', 'agent': 'Execution Agent', 'status': 'completed', 'description': 'Trained 2 models', 'duration_ms': 4200},
          {'id': 'critic_optimization', 'order': 5, 'name': 'Critic & Optimization', 'agent': 'Critic & Optimization', 'status': 'completed', 'description': 'Accepted', 'duration_ms': 800},
          {'id': 'final_evaluation', 'order': 6, 'name': 'Final Evaluation', 'agent': 'Final Evaluator', 'status': 'completed', 'description': 'Evaluated', 'duration_ms': 410},
          {'id': 'reports_artifacts', 'order': 7, 'name': 'Reports & Artifacts', 'agent': 'Reporting Agent', 'status': 'completed', 'description': 'Markdown ready; PDF failed', 'duration_ms': 250},
        ],
        'artifacts': [
          {'kind': 'report_md', 'name': 'Experiment Markdown Report', 'file_type': 'Markdown (.md)', 'status': 'available', 'download_kind': 'report_md'},
          {'kind': 'model', 'name': 'Trained Model Artifact', 'file_type': 'Pickle Pipeline (.pkl / .zip bundle)', 'status': 'available', 'download_kind': 'bundle'},
        ],
      },
    });

    expect(find.text('1. Dataset Profiling'), findsOneWidget);
    expect(find.text('2. Assessment & Target Approval'), findsOneWidget);
    expect(find.text('3. Planning'), findsOneWidget);
    expect(find.text('4. Model Execution'), findsOneWidget);
    expect(find.text('5. Critic & Optimization'), findsOneWidget);
    expect(find.text('6. Final Evaluation'), findsOneWidget);
    expect(find.text('7. Reports & Artifacts'), findsOneWidget);

    expect(find.text('Critic: accept'), findsOneWidget);
    expect(find.text('Reports & Artifacts'), findsOneWidget);
    expect(find.text('PDF failed'), findsOneWidget);
    expect(find.text('Experiment Markdown Report'), findsOneWidget);
    expect(find.text('Trained Model Artifact'), findsOneWidget);
    expect(find.text('Professional PDF Report'), findsNothing);
    expect(find.text('Technical execution details'), findsOneWidget);
  });

  test('resolveWorkflowSnapshot derives waiting_approval and failed states when backend workflow is absent', () {
    final waitingExp = MlExperiment.fromJson({
      'id': 'e2',
      'datasetId': 'd1',
      'name': 'Churn Run',
      'objective': 'Predict Exited',
      'status': 'AwaitingApproval',
      'threadId': 'thr-2',
      'currentNode': 'human_approval',
      'pendingInterrupt': {'kind': 'assessment_approval', 'target_column': 'Exited'},
    });
    final wf = resolveWorkflowSnapshot(waitingExp, {'trace': ['load_dataset', 'data_cleaning', 'data_profiling', 'assessment']});
    expect(wf.stages.length, 7);
    expect(wf.stages[0].status, 'completed');
    expect(wf.stages[1].status, 'waiting_approval');
    expect(wf.stages[2].status, 'pending');
    expect(wf.stages[6].status, 'pending');
  });
}
