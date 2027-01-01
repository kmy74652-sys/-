/// Parameters accepted by the legacy two-argument
/// `mobile_submit_task_report(task_id, values)` RPC.
///
/// Idempotency remains available to the newer snapshot-form RPC. The legacy
/// endpoint does not declare an idempotency-key argument.
Map<String, dynamic> buildLegacyTaskReportRpcParams({
  required String taskId,
  required Map<String, dynamic> values,
}) => {
  'p_task_id': taskId,
  'p_values': values,
};
