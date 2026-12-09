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

String? _nonEmpty(String? value) {
  final normalized = value?.trim();
  return normalized == null || normalized.isEmpty ? null : normalized;
}
