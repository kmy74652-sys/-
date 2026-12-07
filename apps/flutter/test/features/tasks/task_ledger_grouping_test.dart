import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/features/tasks/task_ledger_grouping.dart';

void main() {
  final tasks = [
    {'id': 'a', 'title': 'عنوان مكرر'},
    {'id': 'b', 'title': 'عنوان مكرر'},
    {'id': 'c', 'title': 'عنوان مكرر'},
    {'id': 'd', 'title': 'عنوان منفرد'},
  ];

  test('groups only tasks sharing the same stable group identifier', () {
    final buckets = groupTaskLedgerEntries(
      tasks,
      {'a': 'group-1', 'b': 'group-1', 'c': 'group-2'},
      groupSimilarTasks: true,
    );

    expect(buckets, hasLength(3));
    expect(buckets[0].groupId, 'group-1');
    expect(buckets[0].tasks.map((task) => task['id']), ['a', 'b']);
    expect(buckets[1].groupId, isNull);
    expect(buckets[1].tasks.single['id'], 'c');
    expect(buckets[2].groupId, isNull);
    expect(buckets[2].tasks.single['id'], 'd');
  });

  test('leaves every task separate when grouping is disabled', () {
    final buckets = groupTaskLedgerEntries(
      tasks,
      {'a': 'group-1', 'b': 'group-1'},
      groupSimilarTasks: false,
      fallbackGroupIdByTask: const {
        'a': 'employee:same-title',
        'b': 'employee:same-title',
      },
    );

    expect(buckets, hasLength(tasks.length));
    expect(buckets.every((bucket) => bucket.groupId == null), isTrue);
    expect(buckets.map((bucket) => bucket.tasks.single['id']), ['a', 'b', 'c', 'd']);
  });

  test('groups approved, late, and reissued new tasks with the same name', () {
    final repeatedTasks = [
      {
        'id': 'day-1',
        'organization_id': 'org-1',
        'assigned_to': 'employee-1',
        'title': 'الجدول الموحد - تنظيف وترتيب المحل',
        'status': 'approved',
      },
      {
        'id': 'day-2',
        'organization_id': 'org-1',
        'assigned_to': 'employee-1',
        'title': 'تنظيف   وترتيب المحل',
        'status': 'late',
      },
      {
        'id': 'reissued-day-3',
        'organization_id': 'org-1',
        'assigned_to': 'employee-1',
        'title': 'تنظيف وترتيب المحل',
        'status': 'pending',
      },
      {
        'id': 'other-employee',
        'organization_id': 'org-1',
        'assigned_to': 'employee-2',
        'title': 'تنظيف وترتيب المحل',
        'status': 'late',
      },
      {
        'id': 'different-name',
        'organization_id': 'org-1',
        'assigned_to': 'employee-1',
        'title': 'جرد المجموعة',
        'status': 'late',
      },
    ];
    final fallbackIds = {
      for (final task in repeatedTasks)
        if (taskLedgerStatusCanGroup('${task['status']}'))
          '${task['id']}': taskNameGroupingKey(task),
    };

    final buckets = groupTaskLedgerEntries(
      repeatedTasks,
      const {},
      groupSimilarTasks: true,
      fallbackGroupIdByTask: fallbackIds,
    );

    expect(buckets, hasLength(3));
    expect(buckets.first.groupId, 'employee-task:org-1:employee-1:تنظيف وترتيب المحل');
    expect(
      buckets.first.tasks.map((task) => task['id']),
      ['day-1', 'day-2', 'reissued-day-3'],
    );
    expect(buckets[1].tasks.single['id'], 'other-employee');
    expect(buckets[2].tasks.single['id'], 'different-name');
  });

  test('shows similar task rows in one display bucket without dropping records', () {
    final duplicateDisplayRows = [
      {
        'id': 'high-priority',
        'organization_id': 'org-1',
        'assigned_to': 'employee-1',
        'title': 'تكليف عمال لترتيب وجرد المجموعة',
        'status': 'new',
        'priority': 'high',
      },
      {
        'id': 'normal-priority',
        'organization_id': 'org-1',
        'assigned_to': 'employee-1',
        'title': 'تكليف عمال لترتيب وجرد المجموعة',
        'status': 'received',
        'priority': 'normal',
      },
    ];

    final buckets = groupSimilarTaskRowsForDisplay(duplicateDisplayRows);

    expect(buckets, hasLength(1));
    expect(buckets.single.tasks, hasLength(2));
    expect(
      buckets.single.tasks.map((task) => task['id']),
      ['high-priority', 'normal-priority'],
    );
    expect(buckets.single.tasks.map((task) => task['status']), ['new', 'received']);
    expect(buckets.single.tasks.map((task) => task['priority']), ['high', 'normal']);
  });

  test('normalizes repeated names but keeps different organizations separate', () {
    final first = {
      'id': 'a',
      'organization_id': 'org-a',
      'assigned_to': 'employee-1',
      'title': 'الجدول الموحد • ترتيب المخزن',
    };
    final second = {
      'id': 'b',
      'organization_id': 'org-b',
      'assigned_to': 'employee-1',
      'title': 'ترتيب المخزن',
    };

    expect(taskNameGroupingKey(first), isNotEmpty);
    expect(taskNameGroupingKey(first), isNot(taskNameGroupingKey(second)));
    expect(taskNameGroupingKey({'id': 'unassigned', 'title': 'ترتيب المخزن'}), isEmpty);
  });
}
