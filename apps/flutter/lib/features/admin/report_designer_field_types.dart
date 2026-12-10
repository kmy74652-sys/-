const reportDesignerFieldTypes = <String, String>{
  'short_text': 'نص قصير',
  'long_text': 'نص طويل',
  'number': 'رقم',
  'date': 'التاريخ',
  'select': 'قائمة اختيار',
  'multiselect': 'اختيار متعدد',
  'boolean': 'نعم أو لا',
  'table': 'جدول',
  'image': 'صورة',
  'file': 'ملف',
  'signature': 'توقيع',
  'decision_notes': 'ملاحظات',
};

const legacyNumericReportFieldTypes = <String>{
  'integer',
  'decimal',
  'money',
  'quantity',
  'percentage',
};

const reportDesignerTableColumnTypes = <String, String>{
  'short_text': 'نص',
  'long_text': 'نص طويل',
  'number': 'رقم',
  'select': 'قائمة',
  'boolean': 'نعم/لا',
};

String canonicalReportDesignerFieldType(Object? raw) {
  final type = raw?.toString() ?? '';
  return legacyNumericReportFieldTypes.contains(type) ? 'number' : type;
}

const legacyTaskReportDesignerFieldTypeAliases = <String, String>{
  'text': 'short_text',
  'textarea': 'long_text',
  'checkbox': 'boolean',
  'multi_select': 'multiselect',
  'notes': 'decision_notes',
  'attachment': 'file',
  'rating': 'number',
  'calculated': 'number',
};

String canonicalTaskReportDesignerFieldType(Object? raw) {
  final type = raw?.toString().trim().toLowerCase() ?? '';
  final aliased = legacyTaskReportDesignerFieldTypeAliases[type] ?? type;
  final canonical = canonicalReportDesignerFieldType(aliased);
  return reportDesignerFieldTypes.containsKey(canonical)
      ? canonical
      : 'short_text';
}

String canonicalReportDesignerTableColumnType(Object? raw) {
  final type = raw?.toString() ?? '';
  if (type == 'number' || legacyNumericReportFieldTypes.contains(type)) {
    return 'number';
  }
  return reportDesignerTableColumnTypes.containsKey(type) ? type : 'short_text';
}

String storedReportDesignerTableColumnType(Object? raw) {
  final type = canonicalReportDesignerTableColumnType(raw);
  return type == 'number' ? 'quantity' : type;
}
