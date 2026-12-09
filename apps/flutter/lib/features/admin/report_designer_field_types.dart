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

String canonicalReportDesignerFieldType(Object? raw) {
  final type = raw?.toString() ?? '';
  return legacyNumericReportFieldTypes.contains(type) ? 'number' : type;
}
