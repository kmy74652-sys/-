import 'package:flutter_test/flutter_test.dart';
import 'package:alshaeri_mobile/shared/task_schedule_order.dart';

void main() {
  test('orders task records by due_at and keeps stable ties', () {
    final tasks = <Map<String, dynamic>>[
      {'id': 'later', 'due_at': '2026-12-25T10:00:00Z'},
      {'id': 'first', 'due_at': '2026-12-24T10:00:00Z'},
      {'id': 'same-time', 'due_at': '2026-12-24T10:00:00Z'},
      {'id': 'undated'},
    ];

    final ordered = orderTaskRecordsByDueAt(tasks);

    expect(ordered.map((task) => task['id']).toList(), [
      'first',
      'same-time',
      'later',
      'undated',
    ]);
    expect(tasks.first['id'], 'later');
  });
}
