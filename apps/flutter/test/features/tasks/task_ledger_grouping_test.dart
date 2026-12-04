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
    );

    expect(buckets, hasLength(tasks.length));
    expect(buckets.every((bucket) => bucket.groupId == null), isTrue);
    expect(buckets.map((bucket) => bucket.tasks.single['id']), ['a', 'b', 'c', 'd']);
  });
}
