class TaskLedgerBucket {
  const TaskLedgerBucket({required this.tasks, this.groupId});

  final List<Map<String, dynamic>> tasks;
  final String? groupId;
}

bool taskLedgerStatusCanGroup(String normalizedStatus) =>
    const {'approved', 'late', 'pending'}.contains(normalizedStatus);

/// Builds a stable display grouping key for repeated tasks belonging to the
/// same employee and organization. Callers decide which statuses to group.
String taskNameGroupingKey(Map<String, dynamic> task) {
  var title = '${task['title'] ?? ''}'.trim();
  title = title.replaceFirst(RegExp(r'^الجدول الموحد\s*-\s*'), '').trim();
  final separator = RegExp(r'\s*[·•]\s*').firstMatch(title);
  if (separator != null) title = title.substring(separator.end).trim();
  title = title.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
  final employeeId = '${task['assigned_to'] ?? ''}'.trim();
  final organizationId = '${task['organization_id'] ?? ''}'.trim();
  if (title.isEmpty || employeeId.isEmpty) return '';
  return 'employee-task:$organizationId:$employeeId:$title';
}

List<TaskLedgerBucket> groupSimilarTaskRowsForDisplay(
  List<Map<String, dynamic>> orderedTasks,
) {
  final fallbackGroupIds = <String, String>{};
  for (final task in orderedTasks) {
    final taskId = '${task['id'] ?? ''}';
    final groupId = taskNameGroupingKey(task);
    if (taskId.isNotEmpty && groupId.isNotEmpty) {
      fallbackGroupIds[taskId] = groupId;
    }
  }
  return groupTaskLedgerEntries(
    orderedTasks,
    const {},
    groupSimilarTasks: true,
    fallbackGroupIdByTask: fallbackGroupIds,
  );
}

/// Groups tasks only when explicitly enabled and when they share a stable group
/// identifier or a caller-provided normalized name key.
List<TaskLedgerBucket> groupTaskLedgerEntries(
  List<Map<String, dynamic>> orderedTasks,
  Map<String, String> groupIdByTask, {
  required bool groupSimilarTasks,
  Map<String, String> fallbackGroupIdByTask = const {},
}) {
  if (!groupSimilarTasks) {
    return orderedTasks.map((task) => TaskLedgerBucket(tasks: [task])).toList();
  }

  String? groupIdFor(Map<String, dynamic> task) {
    final taskId = '${task['id'] ?? ''}';
    return fallbackGroupIdByTask[taskId] ?? groupIdByTask[taskId];
  }

  final tasksByGroup = <String, List<Map<String, dynamic>>>{};
  for (final task in orderedTasks) {
    final groupId = groupIdFor(task);
    if (groupId != null && groupId.isNotEmpty) {
      tasksByGroup.putIfAbsent(groupId, () => []).add(task);
    }
  }

  final emittedGroups = <String>{};
  final buckets = <TaskLedgerBucket>[];
  for (final task in orderedTasks) {
    final groupId = groupIdFor(task);
    final members = groupId == null ? null : tasksByGroup[groupId];
    if (groupId == null || members == null || members.length < 2) {
      buckets.add(TaskLedgerBucket(tasks: [task]));
    } else if (emittedGroups.add(groupId)) {
      buckets.add(TaskLedgerBucket(tasks: members, groupId: groupId));
    }
  }
  return buckets;
}
