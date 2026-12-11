import 'dart:convert';

import 'package:alshaeri_mobile/core/task_cache.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('round-trips cached tasks with timestamp and nested values', () {
    final savedAt = DateTime.utc(2026, 11, 22, 10, 30);
    final cached = CachedTasks(
      savedAt: savedAt,
      tasks: [
        {
          'id': 'task-1',
          'title': 'مهمة تجريبية',
          'metadata': {'priority': 'urgent'},
        },
      ],
    );

    final restored = CachedTasks.fromJson(cached.toJson());

    expect(restored, isNotNull);
    expect(restored!.savedAt, savedAt);
    expect(restored.tasks.single['id'], 'task-1');
    expect(restored.tasks.single['metadata'], {'priority': 'urgent'});
  });

  test('rejects malformed cached data', () {
    expect(CachedTasks.fromJson(null), isNull);
    expect(CachedTasks.fromJson({'savedAt': 'not-a-date', 'tasks': []}), isNull);
    expect(
      CachedTasks.fromJson({
        'savedAt': '2026-11-22T10:30:00.000Z',
        'tasks': 'not-a-list',
      }),
      isNull,
    );
  });

  test('persists tasks in SQLite isolated by account', () async {
    SharedPreferences.setMockInitialValues({});
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final firstUser = 'cache-user-a-$suffix';
    final secondUser = 'cache-user-b-$suffix';

    await TaskCache.save(firstUser, [
      {'id': 'task-a', 'title': 'مهمة أ'},
      {'id': 'task-b', 'title': 'مهمة ب'},
    ]);
    await TaskCache.save(secondUser, [
      {'id': 'task-c', 'title': 'مهمة ج'},
    ]);

    final firstCache = await TaskCache.load(firstUser);
    final secondCache = await TaskCache.load(secondUser);

    expect(firstCache?.tasks.map((task) => task['id']), ['task-a', 'task-b']);
    expect(secondCache?.tasks.map((task) => task['id']), ['task-c']);
  });

  test('migrates the legacy preference only after a readable SQLite copy', () async {
    final uid = 'legacy-cache-${DateTime.now().microsecondsSinceEpoch}';
    final legacy = CachedTasks(
      savedAt: DateTime.utc(2026, 11, 22, 10, 30),
      tasks: [
        {'id': 'legacy-task', 'title': 'مهمة محفوظة'},
      ],
    );
    SharedPreferences.setMockInitialValues({
      '@alshaeri/tasks-cache/v1/$uid': jsonEncode(legacy.toJson()),
    });

    final migrated = await TaskCache.load(uid);
    final preferences = await SharedPreferences.getInstance();
    final restored = await TaskCache.load(uid);

    expect(migrated?.tasks.single['id'], 'legacy-task');
    expect(restored?.tasks.single['title'], 'مهمة محفوظة');
    expect(preferences.getString('@alshaeri/tasks-cache/v1/$uid'), isNull);
  });
}
