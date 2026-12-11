import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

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

class CachedTasksPage {
  const CachedTasksPage({
    required this.tasks,
    required this.savedAt,
    required this.totalCount,
    required this.offset,
    required this.limit,
    this.isComplete = true,
  });

  final List<Map<String, dynamic>> tasks;
  final DateTime savedAt;
  final int totalCount;
  final int offset;
  final int limit;
  final bool isComplete;

  bool get hasMore => offset + tasks.length < totalCount;
}

/// Local, per-account task cache.
///
/// Tasks are stored as individual SQLite rows so the cache is not one growing
/// SharedPreferences string. The task screen can read and update bounded pages;
/// only a fully synchronized snapshot is marked complete.
class TaskCache {
  TaskCache._();

  static const _legacyKeyPrefix = '@alshaeri/tasks-cache/v1/';
  static const _databaseName = 'dounhi_task_cache_v2.db';
  static const _tasksTable = 'cached_tasks';
  static const _stateTable = 'task_cache_state';
  static Future<Database>? _databaseFuture;

  static String _legacyKey(String uid) => '$_legacyKeyPrefix$uid';

  static Future<Database> _database() => _databaseFuture ??= _openDatabase();

  static Future<Database> _openDatabase() async {
    final directory = await getDatabasesPath();
    return openDatabase(
      p.join(directory, _databaseName),
      version: 2,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $_tasksTable (
            user_id TEXT NOT NULL,
            task_id TEXT NOT NULL,
            position INTEGER NOT NULL,
            payload TEXT NOT NULL,
            PRIMARY KEY (user_id, task_id)
          )
        ''');
        await db.execute('''
          CREATE TABLE $_stateTable (
            user_id TEXT NOT NULL PRIMARY KEY,
            saved_at TEXT NOT NULL,
            is_complete INTEGER NOT NULL DEFAULT 1
          )
        ''');
        await db.execute(
          'CREATE INDEX cached_tasks_user_position_idx '
          'ON $_tasksTable(user_id, position)',
        );
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute(
            'ALTER TABLE $_stateTable ADD COLUMN '
            'is_complete INTEGER NOT NULL DEFAULT 1',
          );
        }
      },
    );
  }

  static Future<void> _saveToDatabase(
    String uid,
    CachedTasks cached,
  ) async {
    final db = await _database();
    await db.transaction((txn) async {
      final existingRows = await txn.query(
        _tasksTable,
        columns: ['task_id', 'position', 'payload'],
        where: 'user_id = ?',
        whereArgs: [uid],
      );
      final existingById = {
        for (final row in existingRows) '${row['task_id']}': row,
      };
      final incomingIds = <String>{};
      final batch = txn.batch();
      for (var index = 0; index < cached.tasks.length; index++) {
        final task = cached.tasks[index];
        final taskId = '${task['id'] ?? ''}'.trim();
        if (taskId.isEmpty) continue;
        incomingIds.add(taskId);
        final payload = jsonEncode(task);
        final existing = existingById[taskId];
        if (existing != null &&
            existing['payload'] == payload &&
            existing['position'] == index) {
          continue;
        }
        batch.insert(
          _tasksTable,
          {
            'user_id': uid,
            'task_id': taskId,
            'position': index,
            'payload': payload,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      for (final taskId in existingById.keys) {
        if (incomingIds.contains(taskId)) continue;
        batch.delete(
          _tasksTable,
          where: 'user_id = ? AND task_id = ?',
          whereArgs: [uid, taskId],
        );
      }
      await batch.commit(noResult: true);
      await txn.insert(
        _stateTable,
        {
          'user_id': uid,
          'saved_at': cached.savedAt.toUtc().toIso8601String(),
          'is_complete': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  static Future<CachedTasks?> _readLegacy(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_legacyKey(uid));
      if (raw == null || raw.isEmpty) return null;
      return CachedTasks.fromJson(jsonDecode(raw));
    } catch (_) {
      return null;
    }
  }

  static Future<void> _removeLegacy(String uid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_legacyKey(uid));
    } catch (_) {
      // A stale legacy copy is harmless; SQLite remains authoritative.
    }
  }

  static Future<void> save(
    String uid,
    List<Map<String, dynamic>> tasks,
  ) async {
    final cached = CachedTasks(tasks: tasks, savedAt: DateTime.now().toUtc());
    try {
      await _saveToDatabase(uid, cached);
      await _removeLegacy(uid);
    } catch (_) {
      // Preserve an offline fallback if SQLite is temporarily unavailable.
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_legacyKey(uid), jsonEncode(cached.toJson()));
      } catch (_) {
        // Cache failures must not turn a successful server refresh into an
        // apparent task-load failure. The next online load can repopulate it.
      }
    }
  }

  static Future<void> _migrateLegacyBeforeMutation(String uid) async {
    final legacy = await _readLegacy(uid);
    if (legacy == null) return;
    final db = await _database();
    final state = await db.query(
      _stateTable,
      columns: ['saved_at'],
      where: 'user_id = ?',
      whereArgs: [uid],
      limit: 1,
    );
    final savedAt = state.isEmpty
        ? null
        : DateTime.tryParse('${state.first['saved_at'] ?? ''}');
    if (state.isEmpty || savedAt == null || legacy.savedAt.isAfter(savedAt)) {
      await _saveToDatabase(uid, legacy);
    }
    await _removeLegacy(uid);
  }

  static Future<void> upsertTasks(
    String uid,
    List<Map<String, dynamic>> tasks, {
      int? positionOffset,
      bool markIncomplete = false,
      bool markComplete = false,
    }
  ) async {
    if (tasks.isEmpty && !markComplete) return;
    await _migrateLegacyBeforeMutation(uid);
    final uniqueTasks = <String, Map<String, dynamic>>{};
    for (final task in tasks) {
      final taskId = '${task['id'] ?? ''}'.trim();
      if (taskId.isNotEmpty) uniqueTasks[taskId] = task;
    }
    if (uniqueTasks.isEmpty && !markComplete) return;
    final db = await _database();
    await db.transaction((txn) async {
      final cacheState = await txn.query(
        _stateTable,
        columns: ['is_complete'],
        where: 'user_id = ?',
        whereArgs: [uid],
        limit: 1,
      );
      final isComplete = markComplete ||
          (!markIncomplete &&
              cacheState.isNotEmpty &&
              int.tryParse('${cacheState.first['is_complete'] ?? 0}') == 1);
      final positionResult = await txn.rawQuery(
        'SELECT COALESCE(MAX(position), -1) AS max_position '
        'FROM $_tasksTable WHERE user_id = ?',
        [uid],
      );
      var nextPosition =
          (positionResult.first['max_position'] as int? ?? -1) + 1;
      final batch = txn.batch();
      var pageIndex = 0;
      for (final entry in uniqueTasks.entries) {
        final existing = await txn.query(
          _tasksTable,
          columns: ['position'],
          where: 'user_id = ? AND task_id = ?',
          whereArgs: [uid, entry.key],
          limit: 1,
        );
        final position = positionOffset == null
            ? existing.isEmpty
                  ? nextPosition++
                  : (existing.first['position'] as int? ?? nextPosition++)
            : positionOffset + pageIndex;
        pageIndex++;
        batch.insert(
          _tasksTable,
          {
            'user_id': uid,
            'task_id': entry.key,
            'position': position,
            'payload': jsonEncode(entry.value),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      if (uniqueTasks.isNotEmpty) await batch.commit(noResult: true);
      await txn.insert(
        _stateTable,
        {
          'user_id': uid,
          'saved_at': DateTime.now().toUtc().toIso8601String(),
          'is_complete': isComplete ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    await _removeLegacy(uid);
  }

  static Future<void> deleteTasks(String uid, Iterable<String> taskIds) async {
    final ids = taskIds.map((id) => id.trim()).where((id) => id.isNotEmpty).toSet();
    if (ids.isEmpty) return;
    await _migrateLegacyBeforeMutation(uid);
    final db = await _database();
    await db.transaction((txn) async {
      final cacheState = await txn.query(
        _stateTable,
        columns: ['is_complete'],
        where: 'user_id = ?',
        whereArgs: [uid],
        limit: 1,
      );
      final isComplete = cacheState.isNotEmpty &&
          int.tryParse('${cacheState.first['is_complete'] ?? 0}') == 1;
      final batch = txn.batch();
      for (final taskId in ids) {
        batch.delete(
          _tasksTable,
          where: 'user_id = ? AND task_id = ?',
          whereArgs: [uid, taskId],
        );
      }
      await batch.commit(noResult: true);
      await txn.insert(
        _stateTable,
        {
          'user_id': uid,
          'saved_at': DateTime.now().toUtc().toIso8601String(),
          'is_complete': isComplete ? 1 : 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    await _removeLegacy(uid);
  }

  static CachedTasksPage _pageFromSnapshot(
    CachedTasks snapshot, {
    required int offset,
    required int limit,
  }) {
    final start = offset.clamp(0, snapshot.tasks.length).toInt();
    final end = (start + limit).clamp(start, snapshot.tasks.length).toInt();
    return CachedTasksPage(
      tasks: snapshot.tasks.sublist(start, end),
      savedAt: snapshot.savedAt,
      totalCount: snapshot.tasks.length,
      offset: start,
      limit: limit,
    );
  }

  static Future<CachedTasksPage?> loadPage(
    String uid, {
    int offset = 0,
    int limit = 50,
  }) async {
    final safeOffset = offset < 0 ? 0 : offset;
    final safeLimit = limit.clamp(1, 1000).toInt();
    try {
      final db = await _database();
      final legacy = await _readLegacy(uid);
      final state = await db.query(
        _stateTable,
        columns: ['saved_at', 'is_complete'],
        where: 'user_id = ?',
        whereArgs: [uid],
        limit: 1,
      );
      if (state.isNotEmpty) {
        final savedAt = DateTime.tryParse('${state.first['saved_at'] ?? ''}');
        if (legacy != null &&
            (savedAt == null || legacy.savedAt.isAfter(savedAt))) {
          try {
            await _saveToDatabase(uid, legacy);
            await _removeLegacy(uid);
          } catch (_) {
            // Keep the legacy snapshot available until SQLite accepts it.
          }
          return _pageFromSnapshot(
            legacy,
            offset: safeOffset,
            limit: safeLimit,
          );
        }
        if (savedAt == null) {
          return legacy == null
              ? null
              : _pageFromSnapshot(
                  legacy,
                  offset: safeOffset,
                  limit: safeLimit,
                );
        }
        final rows = await db.query(
          _tasksTable,
          columns: ['payload'],
          where: 'user_id = ?',
          whereArgs: [uid],
          orderBy: 'position ASC',
          limit: safeLimit,
          offset: safeOffset,
        );
        final countResult = await db.rawQuery(
          'SELECT COUNT(*) AS total_count FROM $_tasksTable WHERE user_id = ?',
          [uid],
        );
        final totalCount = countResult.first['total_count'] as int? ?? 0;
        final tasks = <Map<String, dynamic>>[];
        for (final row in rows) {
          try {
            final value = jsonDecode('${row['payload'] ?? ''}');
            if (value is Map) tasks.add(Map<String, dynamic>.from(value));
          } catch (_) {
            // Skip corrupt individual rows as the full-cache reader does.
          }
        }
        return CachedTasksPage(
          tasks: tasks,
          savedAt: savedAt.toUtc(),
          totalCount: totalCount,
          offset: safeOffset,
          limit: safeLimit,
          isComplete: int.tryParse('${state.first['is_complete'] ?? 1}') == 1,
        );
      }
      if (legacy == null) return null;
      try {
        await _saveToDatabase(uid, legacy);
        await _removeLegacy(uid);
      } catch (_) {
        // Do not discard the old copy before SQLite accepts the migration.
      }
      return _pageFromSnapshot(
        legacy,
        offset: safeOffset,
        limit: safeLimit,
      );
    } catch (_) {
      final legacy = await _readLegacy(uid);
      return legacy == null
          ? null
          : _pageFromSnapshot(
              legacy,
              offset: safeOffset,
              limit: safeLimit,
            );
    }
  }

  static Future<CachedTasks?> load(String uid) async {
    try {
      final db = await _database();
      final legacy = await _readLegacy(uid);
      final state = await db.query(
        _stateTable,
        columns: ['saved_at'],
        where: 'user_id = ?',
        whereArgs: [uid],
        limit: 1,
      );
      if (state.isNotEmpty) {
        final savedAt = DateTime.tryParse('${state.first['saved_at'] ?? ''}');
        if (legacy != null &&
            (savedAt == null || legacy.savedAt.isAfter(savedAt))) {
          try {
            await _saveToDatabase(uid, legacy);
            await _removeLegacy(uid);
          } catch (_) {
            // Return the newer preference snapshot even if migration cannot
            // complete; it remains available for the next attempt.
          }
          return legacy;
        }
        if (savedAt == null) return legacy;
        final rows = await db.query(
          _tasksTable,
          columns: ['payload'],
          where: 'user_id = ?',
          whereArgs: [uid],
          orderBy: 'position ASC',
        );
        final tasks = <Map<String, dynamic>>[];
        for (final row in rows) {
          try {
            final value = jsonDecode('${row['payload'] ?? ''}');
            if (value is Map) tasks.add(Map<String, dynamic>.from(value));
          } catch (_) {
            // Skip an individually corrupt cache row; the server remains the
            // source of truth and can repopulate it on the next refresh.
          }
        }
        return CachedTasks(tasks: tasks, savedAt: savedAt.toUtc());
      }
      if (legacy == null) return null;
      try {
        await _saveToDatabase(uid, legacy);
        await _removeLegacy(uid);
      } catch (_) {
        // Keep the original preference data until SQLite accepts the copy.
      }
      return legacy;
    } catch (_) {
      // If SQLite cannot be opened, preserve access to the old offline cache.
      return _readLegacy(uid);
    }
  }
}
