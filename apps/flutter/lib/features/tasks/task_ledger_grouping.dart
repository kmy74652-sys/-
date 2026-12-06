class TaskLedgerBucket {
  const TaskLedgerBucket({required this.tasks, this.groupId});

  final List<Map<String, dynamic>> tasks;
  final String? groupId;
}

/// Groups only when explicitly enabled and only by the supplied stable group ID.
List<TaskLedgerBucket> groupTaskLedgerEntries(
  List<Map<String, dynamic>> orderedTasks,
  Map<String, String> groupIdByTask,
  {required bool groupApproved,
  Map<String, String> fallbackGroupIdByTask = const {}}
) {
  if (!groupApproved) {
    return orderedTasks.map((task) => TaskLedgerBucket(tasks: [task])).toList();
  }

  final tasksByGroup = <String, List<Map<String, dynamic>>>{};
  for (final task in orderedTasks) {
    final taskId = '${task['id'] ?? ''}';
    final groupId = fallbackGroupIdByTask[taskId] ?? groupIdByTask[taskId];
    if (groupId != null && groupId.isNotEmpty) {
      tasksByGroup.putIfAbsent(groupId, () => []).add(task);
    }
  }

  final emittedGroups = <String>{};
  final buckets = <TaskLedgerBucket>[];
  for (final task in orderedTasks) {
    final taskId = '${task['id'] ?? ''}';
    final groupId =
        fallbackGroupIdByTask[taskId] ?? groupIdByTask[taskId];
    final members = groupId == null ? null : tasksByGroup[groupId];
    if (groupId == null || members == null || members.length < 2) {
      buckets.add(TaskLedgerBucket(tasks: [task]));
    } else if (emittedGroups.add(groupId)) {
      buckets.add(TaskLedgerBucket(tasks: members, groupId: groupId));
    }
  }
  return buckets;
}
