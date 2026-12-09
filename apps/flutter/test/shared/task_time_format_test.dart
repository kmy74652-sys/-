import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/shared/task_time_format.dart';

void main() {
  group('taskDeadlineAtExecutionEnd', () {
    test('uses the end of a 24-hour execution window', () {
      final due = taskDeadlineAtExecutionEnd('2026-12-10', '14:00 - 16:00')
          .toLocal();

      expect(due.year, 2026);
      expect(due.month, 12);
      expect(due.day, 10);
      expect(due.hour, 16);
      expect(due.minute, 0);
    });

    test('accepts Arabic 12-hour markers', () {
      final due = taskDeadlineAtExecutionEnd(
        '2026-12-10',
        '2:00 م - 4:00 م',
      ).toLocal();

      expect(due.hour, 16);
      expect(due.minute, 0);
    });

    test('moves an overnight end time to the following day', () {
      final due = taskDeadlineAtExecutionEnd(
        '2026-12-10',
        '23:00 - 01:00',
      ).toLocal();

      expect(due.day, 11);
      expect(due.hour, 1);
      expect(due.minute, 0);
    });
  });

  group('formatArabicTaskTimeRange', () {
    test('formats 24-hour values as 12-hour Arabic time', () {
      expect(
        formatArabicTaskTimeRange('14:00 - 16:00'),
        '2:00 م - 4:00 م',
      );
    });

    test('keeps existing Arabic 12-hour values consistent', () {
      expect(
        formatArabicTaskTimeRange('2:00 م - 4:00 م'),
        '2:00 م - 4:00 م',
      );
    });
  });
}
