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
}
