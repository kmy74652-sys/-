/// Shared interpretation of lateness for task lists and performance analytics.
/// A rollover marker remains meaningful after the due date moves forward, so a
/// task is counted once as delayed for its entire lifetime after its first move.
int taskRolloverCount(Map<String, dynamic> task) {
  final value = task['rollover_count'];
  if (value is int) return value;
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

bool taskIsUnifiedScheduleDispatch(Map<String, dynamic> task) {
  final title = (task['title'] ?? '').toString().trim();
  final description = (task['description'] ?? '').toString();
  return description.contains('الجدول الموحد الرسمي:') ||
      title.startsWith('الجدول الموحد -');
}

bool taskIsRolledUnifiedScheduleDispatch(Map<String, dynamic> task) =>
    taskRolloverCount(task) > 0 && taskIsUnifiedScheduleDispatch(task);

bool taskIsOpenRolledUnifiedScheduleDispatch(Map<String, dynamic> task) {
  if (!taskIsRolledUnifiedScheduleDispatch(task)) return false;
  final status = (task['status'] ?? '').toString();
  return !const {
    'completed',
    'completed_approved',
    'report_submitted',
    'cancelled',
  }.contains(status);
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

/// Workflow label for a task in the ledger. A rolled task's current workflow
/// state is authoritative: after management reissues it, its historical
/// rollover marker must not turn the new task back into a late task. The ledger
/// may still display an unrolled overdue task as late independently of metrics.
bool taskShouldDisplayAsLate(
  Map<String, dynamic> task, {
  DateTime? now,
  bool includeOverdueBeforeRollover = false,
}) {
  if (task['deleted_at'] != null) return false;
  final status = (task['status'] ?? '').toString();
  if (!const {'new', 'received', 'in_progress', 'on_hold', 'late'}
      .contains(status)) {
    return false;
  }
  if (status == 'late') return true;
  if (taskRolloverCount(task) > 0) return false;
  if (!includeOverdueBeforeRollover) return false;

  final dueAt = DateTime.tryParse((task['due_at'] ?? '').toString());
  return dueAt != null && dueAt.isBefore(now ?? DateTime.now());
}
