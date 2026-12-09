List<Map<String, dynamic>> filterReportTemplatesByRole(
  List<Map<String, dynamic>> templates,
  String roleCode,
) {
  if (roleCode == 'all') return List<Map<String, dynamic>>.of(templates);
  return templates
      .where((template) => template['role_code']?.toString() == roleCode)
      .toList();
}
