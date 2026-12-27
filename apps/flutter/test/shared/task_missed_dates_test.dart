import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/shared/task_missed_dates.dart';

void main() {
  test('drops stale missed dates from before this dispatch and deduplicates days', () {
    expect(
      missedTaskDatesForDispatch(
        [
          '2026-12-12T10:00:00Z',
          '2026-12-17T08:00:00Z',
          '2026-12-17T11:00:00Z',
        ],
        sentAt: '2026-12-17T07:00:00Z',
      ),
      ['2026-12-17T08:00:00Z'],
    );
  });

  test('preserves distinct missed dates on and after dispatch', () {
    expect(
      missedTaskDatesForDispatch(
        [
          '2026-12-18T10:00:00Z',
          '2026-12-17T08:00:00Z',
        ],
        sentAt: '2026-12-17T07:00:00Z',
      ),
      ['2026-12-17T08:00:00Z', '2026-12-18T10:00:00Z'],
    );
  });

  test('keeps every consecutive missed day as a separate date', () {
    expect(
      missedTaskDatesForDispatch(
        [
          '2026-12-25T20:00:00Z',
          '2026-12-26T20:00:00Z',
          '2026-12-27T20:00:00Z',
        ],
        sentAt: '2026-12-25T08:00:00Z',
      ),
      [
        '2026-12-25T20:00:00Z',
        '2026-12-26T20:00:00Z',
        '2026-12-27T20:00:00Z',
      ],
    );
  });

  test('matches a selected day when a later rollover date is in range', () {
    final selectedDay = DateTime(2026, 12, 26);
    expect(
      isTaskDateWithinRange(
        '2026-12-26T20:00:00Z',
        fromDate: selectedDay,
        toDate: selectedDay,
      ),
      isTrue,
    );
    expect(
      isTaskDateWithinRange(
        '2026-12-25T20:00:00Z',
        fromDate: selectedDay,
        toDate: selectedDay,
      ),
      isFalse,
    );
  });
}
