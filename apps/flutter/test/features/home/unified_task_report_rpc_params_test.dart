import 'package:flutter_test/flutter_test.dart';

import '../../../lib/features/home/unified_task_report_rpc_params.dart';

void main() {
  const commonParams = <String, dynamic>{
    'p_organization_id': 'org-id',
    'p_title': 'مهمة',
  };
  const schema = <Map<String, dynamic>>[
    {'key': 'notes', 'label': 'ملاحظات', 'type': 'textarea'},
  ];

  test('selected report designer template uses template overload parameters', () {
    final params = buildUnifiedTaskReportRpcParams(
      commonParams: commonParams,
      dispatchKey: 'dispatch-1',
      reportRequired: true,
      reportSchema: schema,
      reportTemplateId: 'template-1',
      reportVersionId: 'version-1',
    );

    expect(params['p_report_template_id'], 'template-1');
    expect(params['p_report_version_id'], 'version-1');
    expect(params['p_report_required'], isTrue);
    expect(params['p_idempotency_key'], 'dispatch-1');
    expect(params.containsKey('p_report_schema'), isFalse);
  });

  test('automatic report uses generated-schema overload parameters', () {
    final params = buildUnifiedTaskReportRpcParams(
      commonParams: commonParams,
      dispatchKey: 'dispatch-2',
      reportRequired: true,
      reportSchema: schema,
      reportTemplateId: null,
      reportVersionId: null,
    );

    expect(params['p_report_template_id'], isNull);
    expect(params['p_report_version_id'], isNull);
    expect(params['p_report_schema'], schema);
  });

  test('partial template selection is rejected instead of silently ignored', () {
    expect(
      () => buildUnifiedTaskReportRpcParams(
        commonParams: commonParams,
        dispatchKey: 'dispatch-3',
        reportRequired: true,
        reportSchema: schema,
        reportTemplateId: 'template-1',
        reportVersionId: null,
      ),
      throwsArgumentError,
    );
  });

  test('no-report task does not send either report schema or template', () {
    final params = buildUnifiedTaskReportRpcParams(
      commonParams: commonParams,
      dispatchKey: 'dispatch-4',
      reportRequired: false,
      reportSchema: schema,
      reportTemplateId: 'template-1',
      reportVersionId: 'version-1',
    );

    expect(params['p_report_required'], isFalse);
    expect(params['p_report_template_id'], isNull);
    expect(params['p_report_version_id'], isNull);
    expect(params.containsKey('p_report_schema'), isFalse);
  });

  test('restores each saved manual schema only to its original task', () {
    final schemasByTask = restoreUnifiedTaskReportSchemas(
      tasks: [
        {
          'id': 'existing-task',
          'report_form_snapshot_id': 'existing-snapshot',
        },
        {'id': 'new-task', 'report_form_snapshot_id': null},
      ],
      snapshotsById: {
        'existing-snapshot': {'schema': schema},
      },
    );

    expect(schemasByTask, {'task:existing-task': schema});
    expect(schemasByTask.containsKey('task:new-task'), isFalse);
  });
}
