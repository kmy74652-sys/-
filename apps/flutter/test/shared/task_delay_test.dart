import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/shared/task_delay.dart';

void main() {
  final now = DateTime.utc(2026, 12, 7, 12);

  test('counts an unfinished task after its original deadline as delayed', () {
    expect(
      taskCountsAsDelayed({
        'status': 'new',
        'due_at': '2026-12-07T10:00:00Z',
      }, now: now),
      isTrue,
    );
  });

  test('labels an open overdue task late before its first rollover', () {
    final task = {
      'status': 'new',
      'due_at': '2026-12-07T10:00:00Z',
      'rollover_count': 0,
    };
    expect(taskCountsAsDelayed(task, now: now), isTrue);
    expect(taskShouldDisplayAsLate(task, now: now), isFalse);
    expect(
      taskShouldDisplayAsLate(
        task,
        now: now,
        includeOverdueBeforeRollover: true,
      ),
      isTrue,
    );
  });

  test('does not show a scheduled task late before its execution window ends', () {
    final dueAt = DateTime(2026, 12, 17, 15, 55).toUtc().toIso8601String();
    final task = {
      'status': 'late',
      'due_at': dueAt,
      'description': 'صف الجدول: 15:50 - 15:55 | المهمة | —',
    };

    expect(
      taskShouldDisplayAsLate(task, now: DateTime(2026, 12, 17, 15, 49)),
      isFalse,
    );
    expect(
      taskShouldDisplayAsLate(task, now: DateTime(2026, 12, 17, 15, 56)),
      isTrue,
    );
  });

  test('an overdue task awaiting revision keeps its workflow label', () {
    expect(
      taskShouldDisplayAsLate({
        'status': 'needs_revision',
        'due_at': '2026-12-07T10:00:00Z',
      }, now: now),
      isFalse,
    );
  });

  test('keeps a rolled task late when its next due date was moved forward', () {
    final task = {
      'status': 'late',
      'due_at': '2026-12-08T10:00:00Z',
      'rollover_count': 1,
    };

    expect(taskShouldDisplayAsLate(task, now: now), isTrue);
    expect(
      taskShouldDisplayAsLate(
        task,
        now: now,
        includeOverdueBeforeRollover: true,
      ),
      isTrue,
    );
  });

  test('rollover history does not override a reopened status', () {
    final task = {
      'id': 'same-task-id',
      'status': 'new',
      'due_at': '2026-12-08T10:00:00Z',
      'first_missed_due_at': '2026-12-06T10:00:00Z',
      'rollover_count': 2,
    };
    expect(taskCountsAsDelayed(task, now: now), isTrue);
    expect(taskShouldDisplayAsLate(task), isFalse);
    expect(
      taskShouldDisplayAsLate(task, includeOverdueBeforeRollover: true),
      isFalse,
    );
    // Metric is task-based, not rollover-event-based: this task contributes one.
    expect([task].where((item) => taskCountsAsDelayed(item, now: now)).length, 1);
  });

  test('reissued rolled task stays new until next rollover', () {
    final task = {
      'status': 'new',
      'due_at': '2026-12-07T10:00:00Z',
      'rollover_count': 1,
    };
    expect(taskCountsAsDelayed(task, now: now), isTrue);
    expect(
      taskShouldDisplayAsLate(
        task,
        now: now,
        includeOverdueBeforeRollover: true,
      ),
      isFalse,
    );
    expect(taskIsLateForHomeMetric(task, now: now), isFalse);
  });

  test('only rolled unified dispatches are routed to approved tasks', () {
    expect(
      taskIsRolledUnifiedScheduleDispatch({
        'title': 'الجدول الموحد - تنظيف المحل',
        'rollover_count': 1,
      }),
      isTrue,
    );
    expect(
      taskIsRolledUnifiedScheduleDispatch({
        'description': 'الجدول الموحد الرسمي: ...',
        'rollover_count': 0,
      }),
      isFalse,
    );
    expect(
      taskIsRolledUnifiedScheduleDispatch({
        'title': 'مهمة يدوية',
        'rollover_count': 1,
      }),
      isFalse,
    );
    expect(
      taskIsOpenRolledUnifiedScheduleDispatch({
        'title': 'الجدول الموحد - مكتملة',
        'rollover_count': 1,
        'status': 'completed_approved',
      }),
      isFalse,
    );
  });

  test('completion after rollover remains delayed in performance history', () {
    expect(
      taskCountsAsDelayed({
        'status': 'completed_approved',
        'due_at': '2026-12-07T10:00:00Z',
        'rollover_count': 1,
        'updated_at': '2026-12-07T11:00:00Z',
      }, now: now),
      isTrue,
    );
  });

  test('reissued rolled tasks leave the approved reissue list', () {
    for (final status in ['new', 'pending', 'received', 'in_progress']) {
      expect(
        taskIsOpenRolledUnifiedScheduleDispatch({
          'title': 'الجدول الموحد - مهمة',
          'rollover_count': 1,
          'status': status,
        }),
        isFalse,
        reason: 'A task in $status has already been reissued or started.',
      );
    }
    expect(
      taskIsOpenRolledUnifiedScheduleDispatch({
        'title': 'الجدول الموحد - مهمة',
        'rollover_count': 1,
        'status': 'late',
      }),
      isTrue,
    );
  });

  test('a report waiting for review remains delayed but keeps its workflow label', () {
    final task = {
      'status': 'report_submitted',
      'due_at': '2026-12-08T10:00:00Z',
      'rollover_count': 1,
    };
    expect(taskCountsAsDelayed(task, now: now), isTrue);
    expect(taskShouldDisplayAsLate(task), isFalse);
  });

  test('unrolled completion on time is not delayed', () {
    expect(
      taskCountsAsDelayed({
        'status': 'completed_approved',
        'due_at': '2026-12-07T10:00:00Z',
        'updated_at': '2026-12-07T09:55:00Z',
      }, now: now),
      isFalse,
    );
  });

  test('home late metric includes an approved task completed after its due date', () {
    expect(
      taskIsLateForHomeMetric({
        'status': 'approved',
        'due_at': '2026-12-07T10:00:00Z',
        'completed_at': '2026-12-07T11:00:00Z',
      }, now: now),
      isTrue,
    );
    expect(
      taskIsLateForHomeMetric({
        'status': 'completed_approved',
        'due_at': '2026-12-07T10:00:00Z',
        'completed_at': '2026-12-07T09:55:00Z',
      }, now: now),
      isFalse,
    );
  });

  test('home late metric excludes cancelled tasks and unrelated rollover history', () {
    expect(
      taskIsLateForHomeMetric({
        'status': 'cancelled',
        'due_at': '2026-12-07T10:00:00Z',
        'rollover_count': 3,
      }, now: now),
      isFalse,
    );
    expect(
      taskIsLateForHomeMetric({
        'status': 'new',
        'due_at': '2026-12-08T10:00:00Z',
        'rollover_count': 3,
      }, now: now),
      isFalse,
    );
  });

  test('cancelled or deleted tasks are excluded even if marked rolled', () {
    expect(
      taskCountsAsDelayed({
        'status': 'cancelled',
        'rollover_count': 2,
      }, now: now),
      isFalse,
    );
    expect(
      taskCountsAsDelayed({
        'status': 'new',
        'deleted_at': '2026-12-07T11:00:00Z',
        'rollover_count': 1,
      }, now: now),
      isFalse,
    );
  });
}
