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
