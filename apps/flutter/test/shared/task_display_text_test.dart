import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/shared/task_display_text.dart';

void main() {
  group('taskDisplayText', () {
    test('removes the internal accountant prefix from task titles', () {
      expect(
        taskDisplayText('الجدول الموحد - المحاسب · تعبئة تقرير نهاية الدوام'),
        'تعبئة تقرير نهاية الدوام',
      );
    });

    test('removes the old task prefix without a role separator', () {
      expect(taskDisplayText('الجدول الموحد - ترتيب المخزن'), 'ترتيب المخزن');
    });

    test('removes the forbidden phrase from notification text', () {
      expect(
        taskDisplayText('المهمة «الجدول الموحد - المحاسب · تعبئة التقرير» أُسندت إليك'),
        'المهمة «تعبئة التقرير» أُسندت إليك',
      );
    });

    test('removes the exact forbidden phrase inside notification text', () {
      expect(
        taskDisplayText('المهمة «الجدول الموحد - المحاسب» أُسندت إليك'),
        'المهمة «» أُسندت إليك',
      );
    });

    test('leaves ordinary task titles unchanged', () {
      expect(taskDisplayText('ترتيب المخزن'), 'ترتيب المخزن');
    });

    test('uses a fallback when the internal prefix is the whole title', () {
      expect(
        taskDisplayText('الجدول الموحد - المحاسب', fallback: 'مهمة'),
        'مهمة',
      );
    });
  });
}
