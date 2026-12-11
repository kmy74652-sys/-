import 'package:alshaeri_mobile/shared/delete_error_messages.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('taskDeleteErrorMessage', () {
    test('explains the exact active management-role requirement', () {
      final message = taskDeleteErrorMessage(
        PostgrestException(
          message: 'management_role_required',
          code: '42501',
        ),
      );

      expect(message, contains('صاحب المؤسسة'));
      expect(message, contains('المدير التنفيذي'));
      expect(message, contains('لم تُحذف المهمة'));
      expect(message, isNot(contains('42501')));
    });

    test('explains when the task is no longer available', () {
      final message = taskDeleteErrorMessage(
        PostgrestException(
          message: 'task_not_found',
          code: 'P0002',
        ),
      );

      expect(message, contains('غير موجودة'));
      expect(message, contains('لم تعد متاحة'));
    });
  });

  group('reportTemplateDeleteErrorMessage', () {
    test('explains each protected historical-data relation', () {
      final cases = <String, String>{
        'report_template_has_snapshots': 'نماذج محفوظة',
        'report_template_has_submissions': 'تقارير مرسلة محفوظة',
        'report_template_has_dynamic_reports': 'تقارير موظفين محفوظة',
      };

      for (final entry in cases.entries) {
        final message = reportTemplateDeleteErrorMessage(
          PostgrestException(message: entry.key, code: '23503'),
        );
        expect(message, contains(entry.value));
        expect(message, contains('أبقيناه'));
      }
    });

    test('explains permission rejection without exposing raw SQL state', () {
      final message = reportTemplateDeleteErrorMessage(
        PostgrestException(
          message: 'management_role_required',
          code: '42501',
        ),
      );

      expect(message, contains('صاحب المؤسسة'));
      expect(message, contains('المدير التنفيذي'));
      expect(message, isNot(contains('42501')));
    });

    test('includes the service reason and code for an unknown server error', () {
      final message = reportTemplateDeleteErrorMessage(
        PostgrestException(
          message: 'policy_check_failed',
          details: 'template retention rule',
          code: 'P0001',
        ),
      );

      expect(message, contains('policy_check_failed'));
      expect(message, contains('template retention rule'));
      expect(message, contains('P0001'));
    });
  });
}
