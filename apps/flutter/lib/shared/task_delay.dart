/// Shared interpretation of lateness for task lists and performance analytics.
/// A rollover marker remains meaningful after the due date moves forward, so a
/// task is counted once as delayed for its entire lifetime after its first move.
int taskRolloverCount(Map<String, dynamic> task) {
  final value = task['rollover_count'];
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

bool taskCountsAsDelayed(Map<String, dynamic> task, {DateTime? now}) {
  final status = (task['status'] ?? '').toString();
  if (task['deleted_at'] != null || status == 'cancelled') return false;
  if (status == 'late' || taskRolloverCount(task) > 0) return true;

  final dueAt = DateTime.tryParse((task['due_at'] ?? '').toString());
  if (dueAt == null) return false;

  const completedStatuses = {'completed_approved', 'completed'};
  if (completedStatuses.contains(status)) {
    final completedAt = DateTime.tryParse(
      (task['completed_at'] ?? task['updated_at'] ?? '').toString(),
    );
    return completedAt != null && completedAt.isAfter(dueAt);
  }

  return dueAt.isBefore(now ?? DateTime.now());
}

/// The workflow label remains "submitted" or "rejected" when that action is
/// more useful to the employee; otherwise a rolled-over open task is labeled late.
bool taskShouldDisplayAsLate(Map<String, dynamic> task) {
  if (task['deleted_at'] != null || taskRolloverCount(task) <= 0) return false;
  final status = (task['status'] ?? '').toString();
  return const {
    'new',
    'received',
    'in_progress',
    'on_hold',
    'late',
  }.contains(status);
}
