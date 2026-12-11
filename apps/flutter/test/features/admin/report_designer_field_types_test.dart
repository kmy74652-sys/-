import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/admin/report_designer_field_types.dart';

void main() {
  test('designer exposes only the requested field types in order', () {
    expect(reportDesignerFieldTypes.values, [
      'نص قصير',
      'نص طويل',
      'رقم',
      'التاريخ',
      'قائمة اختيار',
      'اختيار متعدد',
      'نعم أو لا',
      'جدول',
      'صورة',
      'ملف',
      'توقيع',
      'ملاحظات',
    ]);
    expect(
      reportDesignerFieldTypes.keys.toSet().length,
      reportDesignerFieldTypes.length,
    );
  });

  test('legacy numeric field types resolve to the unified number type', () {
    for (final legacy in legacyNumericReportFieldTypes) {
      expect(canonicalReportDesignerFieldType(legacy), 'number');
    }
    expect(canonicalReportDesignerFieldType('date'), 'date');
  });

  test('legacy task report schema types resolve to designer field types', () {
    expect(canonicalTaskReportDesignerFieldType('text'), 'short_text');
    expect(canonicalTaskReportDesignerFieldType('textarea'), 'long_text');
    expect(canonicalTaskReportDesignerFieldType('checkbox'), 'boolean');
    expect(canonicalTaskReportDesignerFieldType('multi_select'), 'multiselect');
    expect(canonicalTaskReportDesignerFieldType('attachment'), 'file');
    expect(canonicalTaskReportDesignerFieldType('rating'), 'number');
    expect(canonicalTaskReportDesignerFieldType('calculated'), 'number');
    expect(canonicalTaskReportDesignerFieldType('unknown'), 'short_text');
  });

  test('table columns expose one Arabic numeric type', () {
    expect(reportDesignerTableColumnTypes['number'], 'رقم');
    expect(reportDesignerTableColumnTypes.keys, isNot(contains('quantity')));
  });

  test('legacy numeric table columns display and store compatibly', () {
    expect(canonicalReportDesignerTableColumnType('integer'), 'number');
    expect(canonicalReportDesignerTableColumnType('money'), 'number');
    expect(canonicalReportDesignerTableColumnType('quantity'), 'number');
    expect(storedReportDesignerTableColumnType('number'), 'quantity');
  });

  test('non-numeric table column types remain unchanged', () {
    expect(canonicalReportDesignerTableColumnType('long_text'), 'long_text');
    expect(storedReportDesignerTableColumnType('select'), 'select');
  });

  test('table columns normalize legacy keys, options, and required values', () {
    final columns = normalizeReportDesignerTableColumns([
      {
        'key': 'amount',
        'label': 'المبلغ',
        'type': 'decimal',
        'is_required': true,
        'options': ['أول', 'ثان'],
      },
      'ملاحظة',
    ]);

    expect(columns, hasLength(2));
    expect(columns.first['type'], 'number');
    expect(columns.first['required'], isTrue);
    expect(columns.first['options'], ['أول', 'ثان']);
    expect(columns.last['key'], 'ملاحظة');
    expect(columns.last['type'], 'short_text');
  });

  test('report schema stores numeric table columns compatibly', () {
    final schema = reportSchemaForStorage([
      {
        'key': 'items',
        'label': 'البنود',
        'type': 'table',
        'config': {
          'columns': [
            {
              'key': 'count',
              'label': 'الكمية',
              'type': 'number',
              'required': true,
            },
            {
              'key': 'status',
              'label': 'الحالة',
              'type': 'select',
              'options': ['مكتمل', 'مؤجل'],
            },
          ],
        },
      },
    ]);

    final columns = (schema.single['config'] as Map)['columns'] as List;
    expect((columns[0] as Map)['type'], 'quantity');
    expect((columns[1] as Map)['options'], ['مكتمل', 'مؤجل']);
    expect(schema.single['type'], 'table');
  });

  test('report schema storage normalizes a legacy field_key', () {
    final schema = reportSchemaForStorage([
      {'field_key': 'result_value', 'label': 'النتيجة', 'type': 'textarea'},
    ]);

    expect(schema.single['key'], 'result_value');
    expect(schema.single['type'], 'long_text');
  });

  test('automatic task report schemas validate their RPC contract', () {
    final valid = [
      {'key': 'result_value', 'label': 'النتيجة', 'type': 'textarea'},
      {'key': 'completion', 'label': 'نسبة الإنجاز', 'type': 'number'},
    ];

    expect(validateTaskReportSchemaForStorage(valid), isNull);
    expect(
      validateTaskReportSchemaForStorage(
        List.generate(
          30,
          (index) => {
            'key': 'field_$index',
            'label': 'حقل $index',
            'type': 'text',
          },
        ),
      ),
      isNull,
    );
    expect(
      validateTaskReportSchemaForStorage(const []),
      contains('حقلًا واحدًا'),
    );
    expect(
      validateTaskReportSchemaForStorage(
        List.generate(
          31,
          (index) => {
            'key': 'field_$index',
            'label': 'حقل $index',
            'type': 'text',
          },
        ),
      ),
      contains('30'),
    );
  });

  test('automatic task report schemas reject invalid keys, labels, and duplicates', () {
    expect(
      validateTaskReportSchemaForStorage([
        {'key': 'bad key', 'label': 'النتيجة', 'type': 'text'},
      ]),
      contains('مفتاح الحقل'),
    );
    expect(
      validateTaskReportSchemaForStorage([
        {'key': 'result', 'label': ' ', 'type': 'text'},
      ]),
      contains('اسمًا واضحًا'),
    );
    expect(
      validateTaskReportSchemaForStorage([
        {'key': 'result', 'label': 'النتيجة', 'type': 'text'},
        {'key': 'RESULT', 'label': 'النتيجة الثانية', 'type': 'number'},
      ]),
      contains('مكرر'),
    );
  });
}
