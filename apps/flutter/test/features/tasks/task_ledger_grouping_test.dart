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
      groupApproved: true,
    );

    expect(buckets, hasLength(3));
    expect(buckets[0].groupId, 'group-1');
    expect(buckets[0].tasks.map((task) => task['id']), ['a', 'b']);
    expect(buckets[1].groupId, isNull);
    expect(buckets[1].tasks.single['id'], 'c');
    expect(buckets[2].groupId, isNull);
    expect(buckets[2].tasks.single['id'], 'd');
  });

  test('leaves every task separate when approved grouping is disabled', () {
    final buckets = groupTaskLedgerEntries(
      tasks,
      {'a': 'group-1', 'b': 'group-1'},
      groupApproved: false,
      fallbackGroupIdByTask: const {
        'a': 'employee:same-title',
        'b': 'employee:same-title',
      },
    );

    expect(buckets, hasLength(tasks.length));
    expect(buckets.every((bucket) => bucket.groupId == null), isTrue);
    expect(buckets.map((bucket) => bucket.tasks.single['id']), ['a', 'b', 'c', 'd']);
  });

  test('groups repeated approved task type for the same employee', () {
    final repeatedTasks = [
      {'id': 'day-1', 'title': 'تكليف عمال لتنظيف وترتيب المحل'},
      {'id': 'day-2', 'title': 'تكليف عمال لتنظيف وترتيب المحل'},
      {'id': 'other-employee', 'title': 'تكليف عمال لتنظيف وترتيب المحل'},
    ];
    final buckets = groupTaskLedgerEntries(
      repeatedTasks,
      const {'day-1': 'cycle-1', 'day-2': 'cycle-2'},
      groupApproved: true,
      fallbackGroupIdByTask: const {
        'day-1': 'employee-1:same-title',
        'day-2': 'employee-1:same-title',
        'other-employee': 'employee-2:same-title',
      },
    );

    expect(buckets, hasLength(2));
    expect(buckets.first.groupId, 'employee-1:same-title');
    expect(buckets.first.tasks.map((task) => task['id']), ['day-1', 'day-2']);
    expect(buckets.last.groupId, isNull);
    expect(buckets.last.tasks.single['id'], 'other-employee');
  });
}
