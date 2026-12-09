import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/home/unified_task_schedule.dart';

void main() {
  test('uses the end of a normal execution window as the deadline', () {
    final deadline = unifiedTaskDueAt('2026-12-09', '08:00 - 22:30');
    final localEnd = DateTime(2026, 12, 9, 22, 30);

    expect(deadline.isUtc, isTrue);
    expect(deadline, localEnd.toUtc());
    expect(deadline.toLocal().hour, 22);
    expect(deadline.toLocal().minute, 30);
  });

  test('uses the 08:30 end of the 07:50-08:30 window', () {
    final deadline = unifiedTaskDueAt('2026-12-09', '07:50 - 08:30');

    expect(deadline, DateTime(2026, 12, 9, 8, 30).toUtc());
  });

  test('keeps a single execution time as its deadline', () {
    final deadline = unifiedTaskDueAt('2026-12-09', '09:00');
    final localTime = DateTime(2026, 12, 9, 9);

    expect(deadline, localTime.toUtc());
    expect(deadline.toLocal().hour, 9);
    expect(deadline.toLocal().minute, 0);
  });

  test('moves an overnight window end to the following local date', () {
    final deadline = unifiedTaskDueAt('2026-12-09', '23:30 - 01:15');
    final localEnd = DateTime(2026, 12, 10, 1, 15);

    expect(deadline, localEnd.toUtc());
    expect(deadline.toLocal().year, 2026);
    expect(deadline.toLocal().month, 12);
    expect(deadline.toLocal().day, 10);
    expect(deadline.toLocal().hour, 1);
    expect(deadline.toLocal().minute, 15);
  });

  test('understands Arabic AM/PM markers in a range', () {
    final deadline = unifiedTaskDueAt('2026-12-09', '10:00 م - 1:15 ص');
    final localEnd = DateTime(2026, 12, 10, 1, 15);

    expect(deadline, localEnd.toUtc());
  });

  test('restores the saved start date when editing an overnight task', () {
    expect(
      unifiedTaskAppointmentDateFromDescription(
        'صف الجدول: 23:30 - 01:15 | جرد | تقرير\n'
        'موعد المهمة: 2026-12-09',
        '2026-12-09T22:15:00Z',
      ),
      '2026-12-09',
    );
  });

  test('uses the local due date only for legacy descriptions without a date', () {
    final expectedLocalDate = DateTime.parse(
      '2026-12-09T22:15:00Z',
    ).toLocal().toIso8601String().split('T').first;

    expect(
      unifiedTaskAppointmentDateFromDescription(
        'وصف قديم دون تاريخ موعد',
        '2026-12-09T22:15:00Z',
      ),
      expectedLocalDate,
    );
  });
}
