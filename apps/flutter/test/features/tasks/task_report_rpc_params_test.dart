import 'package:flutter_test/flutter_test.dart';

import '../../../lib/features/tasks/task_report_rpc_params.dart';

void main() {
  test('legacy task report RPC receives only its declared arguments', () {
    final params = buildLegacyTaskReportRpcParams(
      taskId: 'task-1',
      values: const {'notes': 'تم التنفيذ'},
    );

    expect(params, {
      'p_task_id': 'task-1',
      'p_values': {'notes': 'تم التنفيذ'},
    });
    expect(params.containsKey('p_idempotency_key'), isFalse);
  });
}
