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
  'date': 'تاريخ',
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

String canonicalReportDesignerTableColumnType(
  Object? raw, {
  Object? inputType,
}) {
  final type = raw?.toString() ?? '';
  if (type == 'short_text' && inputType?.toString() == 'date') return 'date';
  if (type == 'number' || legacyNumericReportFieldTypes.contains(type)) {
    return 'number';
  }
  return reportDesignerTableColumnTypes.containsKey(type) ? type : 'short_text';
}

String storedReportDesignerTableColumnType(Object? raw) {
  final type = canonicalReportDesignerTableColumnType(raw);
  if (type == 'number') return 'quantity';
  if (type == 'date') return 'short_text';
  return type;
}

Map<String, dynamic> reportDesignerTableColumnForStorage(
  Map<String, dynamic> source,
) {
  final column = Map<String, dynamic>.from(source);
  final editorType = canonicalReportDesignerTableColumnType(
    column['type'] ?? column['field_type'],
    inputType: column['input_type'],
  );
  final storedType = storedReportDesignerTableColumnType(editorType);
  column['type'] = storedType;
  if (column.containsKey('field_type')) column['field_type'] = storedType;
  if (editorType == 'date') {
    column['input_type'] = 'date';
  } else {
    column.remove('input_type');
  }
  return column;
}

List<Map<String, dynamic>> normalizeReportDesignerTableColumns(
  Object? raw, {
  bool preserveBlankTypes = false,
}) {
  if (raw is! List) return <Map<String, dynamic>>[];
  return raw.asMap().entries.map((entry) {
    final index = entry.key;
    final value = entry.value;
    if (value is String) {
      return <String, dynamic>{
        'key': value,
        'label': value,
        'type': 'short_text',
        'required': false,
        'options': <String>[],
        'validation': <String, dynamic>{},
      };
    }
    final column = value is Map
        ? Map<String, dynamic>.from(value)
        : <String, dynamic>{};
    final rawType = column['type'] ?? column['field_type'];
    final type = preserveBlankTypes &&
            (rawType == null || rawType.toString().trim().isEmpty)
        ? ''
        : canonicalReportDesignerTableColumnType(
            rawType,
            inputType: column['input_type'],
          );
    return <String, dynamic>{
      ...column,
      'key': (column['key'] ?? 'column_${index + 1}').toString(),
      'label': (column['label'] ??
              column['name'] ??
              column['key'] ??
              'column_${index + 1}')
          .toString(),
      'type': type,
      'required': column['required'] == true ||
          column['is_required'] == true,
      'options': column['options'] is List
          ? (column['options'] as List)
                .map((option) => option.toString())
                .toList()
          : <String>[],
      'validation': column['validation'] is Map
          ? Map<String, dynamic>.from(column['validation'] as Map)
          : <String, dynamic>{},
    };
  }).toList();
}

List<Map<String, dynamic>> reportSchemaForStorage(
  List<Map<String, dynamic>> schema,
) => schema.map((source) {
  final field = Map<String, dynamic>.from(source);
  field['key'] ??= field['field_key'];
  final type = canonicalTaskReportDesignerFieldType(
    field['type'] ?? field['field_type'],
  );
  field['type'] = type;
  if (field.containsKey('field_type')) field['field_type'] = type;
  final config = field['config'] is Map
      ? Map<String, dynamic>.from(field['config'] as Map)
      : <String, dynamic>{};
  if (type == 'table' && config['columns'] is List) {
    config['columns'] = normalizeReportDesignerTableColumns(
      config['columns'],
    ).map(reportDesignerTableColumnForStorage).toList();
  }
  field['config'] = config;
  return field;
}).toList();

String? validateTaskReportSchemaForStorage(
  List<Map<String, dynamic>> schema,
) {
  if (schema.isEmpty) return 'أضف حقلًا واحدًا على الأقل إلى نموذج التقرير.';
  if (schema.length > 30) return 'لا يمكن أن يتجاوز نموذج التقرير 30 حقلًا.';

  final seenKeys = <String>{};
  for (var index = 0; index < schema.length; index++) {
    final field = schema[index];
    final fieldNumber = index + 1;
    final key = (field['key'] ?? field['field_key'] ?? '').toString().trim();
    final label = (field['label'] ?? '').toString().trim();
    final rawType = (field['type'] ?? field['field_type'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    final knownType = reportDesignerFieldTypes.containsKey(rawType) ||
        legacyTaskReportDesignerFieldTypeAliases.containsKey(rawType) ||
        legacyNumericReportFieldTypes.contains(rawType);

    if (!RegExp(r'^[A-Za-z0-9_-]{2,80}$').hasMatch(key)) {
      return 'الحقل $fieldNumber: مفتاح الحقل غير صالح.';
    }
    if (!seenKeys.add(key.toLowerCase())) {
      return 'الحقل $fieldNumber: يوجد مفتاح مكرر؛ اجعل مفاتيح الحقول مختلفة.';
    }
    if (label.length < 2 || label.length > 200) {
      return 'الحقل $fieldNumber: اكتب اسمًا واضحًا بين حرفين و200 حرف.';
    }
    if (!knownType) {
      return 'الحقل $fieldNumber: نوع الحقل غير معروف؛ اختر نوعًا من القائمة.';
    }
  }
  return null;
}
