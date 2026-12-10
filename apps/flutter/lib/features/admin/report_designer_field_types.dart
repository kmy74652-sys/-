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

const legacyReportDesignerFieldTypeAliases = <String, String>{
  'text': 'short_text',
  'textarea': 'long_text',
  'integer': 'number',
  'decimal': 'number',
  'money': 'number',
  'quantity': 'number',
  'percentage': 'number',
  'datetime': 'date',
  'date_range': 'date',
  'system_reference': 'short_text',
  'barcode': 'short_text',
  'multi_select': 'multiselect',
  'checkbox': 'boolean',
  'multi_image': 'image',
  'attachment': 'file',
  'rating': 'number',
  'calculated': 'number',
  'notes': 'decision_notes',
};

String canonicalReportDesignerFieldType(Object? raw) {
  final type = raw?.toString().trim().toLowerCase() ?? '';
  return legacyReportDesignerFieldTypeAliases[type] ?? type;
}

String? tryCanonicalReportDesignerFieldType(Object? raw) {
  final canonical = canonicalReportDesignerFieldType(raw);
  return reportDesignerFieldTypes.containsKey(canonical) ? canonical : null;
}

String canonicalTaskReportDesignerFieldType(Object? raw) =>
    tryCanonicalReportDesignerFieldType(raw) ?? 'short_text';

String canonicalReportDesignerTableColumnType(Object? raw) {
  final canonical = canonicalReportDesignerFieldType(raw);
  return reportDesignerTableColumnTypes.containsKey(canonical)
      ? canonical
      : 'short_text';
}

String storedReportDesignerTableColumnType(Object? raw) {
  final canonical = canonicalReportDesignerTableColumnType(raw);
  return canonical == 'number' ? 'quantity' : canonical;
}
