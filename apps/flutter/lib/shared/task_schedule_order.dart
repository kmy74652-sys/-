List<Map<String, dynamic>> orderTaskRecordsByDueAt(
  Iterable<Map<String, dynamic>> tasks,
) {
  final indexed = tasks.toList().asMap().entries.toList();

  DateTime? dueAt(Map<String, dynamic> task) =>
      DateTime.tryParse('${task['due_at'] ?? ''}'.trim());

  indexed.sort((left, right) {
    final leftDueAt = dueAt(left.value);
    final rightDueAt = dueAt(right.value);
    if (leftDueAt == null && rightDueAt != null) return 1;
    if (leftDueAt != null && rightDueAt == null) return -1;
    if (leftDueAt != null && rightDueAt != null) {
      final scheduleOrder = leftDueAt.compareTo(rightDueAt);
      if (scheduleOrder != 0) return scheduleOrder;
    }
    return left.key.compareTo(right.key);
  });

  return indexed.map((entry) => entry.value).toList();
}
