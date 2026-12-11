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

/// Local, per-account task cache.
///
/// Tasks are stored as individual SQLite rows so the cache is not one growing
/// SharedPreferences string. The current screen still requests a complete
/// snapshot; paged reads can be introduced separately without changing the
/// server or the offline fallback contract.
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
      version: 1,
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
            saved_at TEXT NOT NULL
          )
        ''');
        await db.execute(
          'CREATE INDEX cached_tasks_user_position_idx '
          'ON $_tasksTable(user_id, position)',
        );
      },
    );
  }

  static Future<void> _saveToDatabase(
    String uid,
    CachedTasks cached,
  ) async {
    final db = await _database();
    await db.transaction((txn) async {
      await txn.delete(_tasksTable, where: 'user_id = ?', whereArgs: [uid]);
      final batch = txn.batch();
      for (var index = 0; index < cached.tasks.length; index++) {
        final task = cached.tasks[index];
        final taskId = '${task['id'] ?? ''}'.trim();
        if (taskId.isEmpty) continue;
        batch.insert(
          _tasksTable,
          {
            'user_id': uid,
            'task_id': taskId,
            'position': index,
            'payload': jsonEncode(task),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      await txn.insert(
        _stateTable,
        {
          'user_id': uid,
          'saved_at': cached.savedAt.toUtc().toIso8601String(),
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
