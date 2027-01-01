import 'package:flutter_test/flutter_test.dart';

import 'package:alshaeri_mobile/features/home/task_submission_error_message.dart';

void main() {
  test('preserves localized validation details from task submission', () {
    final message = taskSubmissionErrorMessage(
      Exception('أضف حقلًا واحدًا على الأقل إلى نموذج التقرير.'),
    );

    expect(
      message,
      'تعذر إرسال الجدول: أضف حقلًا واحدًا على الأقل إلى نموذج التقرير.',
    );
  });

  test('preserves safe per-row failure summaries from task dispatch', () {
    final message = taskSubmissionErrorMessage(
      Exception(
        'تم إرسال 0 مهمة، وتعذر إرسال 1 مهمة:\n'
        'المهمة 1: الموظف غير مرتبط بهذا المسمى الوظيفي.',
      ),
    );

    expect(message, contains('تعذر إرسال 1 مهمة'));
    expect(message, contains('الموظف غير مرتبط بهذا المسمى الوظيفي'));
  });

  test('preserves Arabic validation detail for an individual task row', () {
    final detail = taskSubmissionErrorDetail(
      Exception('الصف 1 (المهمة): أضف حقلًا واحدًا على الأقل إلى نموذج التقرير.'),
    );

    expect(
      detail,
      'الصف 1 (المهمة): أضف حقلًا واحدًا على الأقل إلى نموذج التقرير.',
    );
  });

  test('maps technical timeout details to the standard network message', () {
    final message = taskSubmissionErrorMessage(
      Exception('TimeoutException: Future not completed'),
    );

    expect(
      message,
      'تعذر إرسال الجدول: تعذر الاتصال بالخدمة. تحقق من الإنترنت ثم حاول مرة أخرى.',
    );
  });
}
