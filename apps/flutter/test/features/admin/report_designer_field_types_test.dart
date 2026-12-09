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
    expect(reportDesignerFieldTypes.keys.toSet().length,
        reportDesignerFieldTypes.length);
  });

  test('legacy numeric field types resolve to the unified number type', () {
    for (final legacy in legacyNumericReportFieldTypes) {
      expect(canonicalReportDesignerFieldType(legacy), 'number');
    }
    expect(canonicalReportDesignerFieldType('date'), 'date');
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
}
