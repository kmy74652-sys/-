import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class CachedTasks {
  const CachedTasks({required this.tasks, required this.savedAt});

  final List<Map<String, dynamic>> tasks;
  final DateTime savedAt;

  Map<String, dynamic> toJson() => {
        'savedAt': savedAt.toUtc().toIso8601String(),
        'tasks': tasks,
      };

  static CachedTasks? fromJson(dynamic value) {
    if (value is! Map) return null;
    try {
      final map = Map<String, dynamic>.from(value);
      final savedAt = DateTime.tryParse('${map['savedAt'] ?? ''}');
      final rawTasks = map['tasks'];
      if (savedAt == null || rawTasks is! List) return null;
      final tasks = rawTasks
          .whereType<Map>()
          .map((task) => Map<String, dynamic>.from(task))
          .toList();
      return CachedTasks(tasks: tasks, savedAt: savedAt.toUtc());
    } catch (_) {
      return null;
    }
  }
}

class TaskCache {
  TaskCache._();

  static const _keyPrefix = '@alshaeri/tasks-cache/v1/';
  static final StreamController<Set<String>> _deletedTaskIdsController =
      StreamController<Set<String>>.broadcast();
  static final StreamController<Set<String>> _invalidatedTaskIdsController =
      StreamController<Set<String>>.broadcast();

  static Stream<Set<String>> get deletedTaskIds =>
      _deletedTaskIdsController.stream;
  static Stream<Set<String>> get invalidatedTaskIds =>
      _invalidatedTaskIdsController.stream;

  static String _key(String uid) => '$_keyPrefix$uid';

  static Future<void> save(
    String uid,
    List<Map<String, dynamic>> tasks,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _key(uid),
      jsonEncode(
        CachedTasks(tasks: tasks, savedAt: DateTime.now().toUtc()).toJson(),
      ),
    );
  }

  static Future<CachedTasks?> load(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key(uid));
      if (raw == null || raw.isEmpty) return null;
      return CachedTasks.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<bool> removeTasks(String uid, Set<String> taskIds) async {
    final ids = taskIds.where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) return true;
    var persisted = true;
    try {
      final cached = await load(uid);
      if (cached != null) {
        final remaining = cached.tasks
            .where((task) => !ids.contains('${task['id'] ?? ''}'))
            .toList();
        final prefs = await SharedPreferences.getInstance();
        persisted = await prefs.setString(
          _key(uid),
          jsonEncode(
            CachedTasks(tasks: remaining, savedAt: DateTime.now().toUtc())
                .toJson(),
          ),
        );
      }
    } catch (_) {
      persisted = false;
    }
    _deletedTaskIdsController.add(Set.unmodifiable(ids));
    return persisted;
  }

  /// Clears the persisted snapshot and asks open screens to reload from Supabase.
  /// An empty taskIds set means all visible task data may have changed.
  static Future<void> invalidate(String uid, Set<String> taskIds) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key(uid));
    } catch (_) {}
    _invalidatedTaskIdsController.add(Set.unmodifiable(taskIds));
  }
}
