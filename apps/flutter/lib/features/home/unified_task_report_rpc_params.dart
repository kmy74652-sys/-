Map<String, dynamic> buildUnifiedTaskReportRpcParams({
  required Map<String, dynamic> commonParams,
  required String dispatchKey,
  required bool reportRequired,
  required List<Map<String, dynamic>> reportSchema,
  required String? reportTemplateId,
  required String? reportVersionId,
}) {
  final templateId = _nonEmpty(reportTemplateId);
  final versionId = _nonEmpty(reportVersionId);
  if (reportRequired && ((templateId == null) != (versionId == null))) {
    throw ArgumentError('report_form_version_required');
  }

  final params = <String, dynamic>{
    ...commonParams,
    'p_report_template_id': reportRequired ? templateId : null,
    'p_report_version_id': reportRequired ? versionId : null,
    'p_report_required': reportRequired,
    'p_idempotency_key': dispatchKey,
  };

  // The 14-argument overload creates a generated schema and deliberately
  // clears template/version IDs. Selected designer templates must use the
  // backward-compatible 13-argument overload instead.
  if (reportRequired && templateId == null) {
    params['p_report_schema'] = reportSchema;
  }
  return params;
}

Map<String, List<Map<String, dynamic>>> restoreUnifiedTaskReportSchemas({
  required Iterable<Map<String, dynamic>> tasks,
  required Map<String, Map<String, dynamic>> snapshotsById,
}) {
  final schemasByTask = <String, List<Map<String, dynamic>>>{};
  for (final task in tasks) {
    final taskId = _nonEmpty(task['id']?.toString());
    final snapshotId = _nonEmpty(task['report_form_snapshot_id']?.toString());
    if (taskId == null || snapshotId == null) continue;
    final rawSchema = snapshotsById[snapshotId]?['schema'];
    if (rawSchema is! List) continue;
    final schema = rawSchema
        .whereType<Map>()
        .map((field) => Map<String, dynamic>.from(field))
        .toList();
    if (schema.isNotEmpty) schemasByTask['task:$taskId'] = schema;
  }
  return schemasByTask;
}

String? _nonEmpty(String? value) {
  final normalized = value?.trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}
