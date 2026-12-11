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

  test('reads a bounded SQLite page and reports the complete cached total', () async {
    final uid = 'paged-cache-${DateTime.now().microsecondsSinceEpoch}';
    await TaskCache.save(uid, [
      for (var index = 0; index < 5; index++)
        {'id': 'task-$index', 'title': 'Synthetic task $index'},
    ]);

    final firstPage = await TaskCache.loadPage(uid, limit: 2);
    final secondPage = await TaskCache.loadPage(uid, offset: 2, limit: 2);

    expect(firstPage?.tasks.map((task) => task['id']), ['task-0', 'task-1']);
    expect(firstPage?.totalCount, 5);
    expect(firstPage?.hasMore, isTrue);
    expect(secondPage?.tasks.map((task) => task['id']), ['task-2', 'task-3']);
    expect(secondPage?.hasMore, isTrue);
  });

  test('tracks when cached task pages do not represent a complete snapshot', () async {
    final uid = 'completion-cache-${DateTime.now().microsecondsSinceEpoch}';
    await TaskCache.save(uid, [
      {'id': 'task-a', 'title': 'A'},
      {'id': 'task-b', 'title': 'B'},
    ]);

    await TaskCache.upsertTasks(
      uid,
      [
        {'id': 'task-a', 'title': 'A refreshed'},
      ],
      positionOffset: 0,
      markIncomplete: true,
    );
    expect((await TaskCache.loadPage(uid))?.isComplete, isFalse);

    await TaskCache.save(uid, [
      {'id': 'task-a', 'title': 'A refreshed'},
      {'id': 'task-b', 'title': 'B'},
    ]);
    expect((await TaskCache.loadPage(uid))?.isComplete, isTrue);
  });

  test('reconciles a full snapshot without retaining removed cached rows', () async {
    final uid = 'snapshot-cache-${DateTime.now().microsecondsSinceEpoch}';
    await TaskCache.save(uid, [
      {'id': 'task-a', 'title': 'A'},
      {'id': 'task-b', 'title': 'B'},
      {'id': 'task-c', 'title': 'C'},
    ]);

    await TaskCache.save(uid, [
      {'id': 'task-b', 'title': 'B updated'},
      {'id': 'task-c', 'title': 'C'},
      {'id': 'task-d', 'title': 'D'},
    ]);

    final page = await TaskCache.loadPage(uid, limit: 10);
    expect(page?.totalCount, 3);
    expect(page?.tasks.map((task) => task['id']), [
      'task-b',
      'task-c',
      'task-d',
    ]);
    expect(page?.tasks.first['title'], 'B updated');
  });

  test('upserts and deletes selected tasks without affecting other accounts', () async {
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final firstUser = 'incremental-cache-a-$suffix';
    final secondUser = 'incremental-cache-b-$suffix';
    await TaskCache.save(firstUser, [
      {'id': 'task-a', 'title': 'A'},
      {'id': 'task-b', 'title': 'B'},
    ]);
    await TaskCache.save(secondUser, [
      {'id': 'task-c', 'title': 'C'},
    ]);

    await TaskCache.upsertTasks(firstUser, [
      {'id': 'task-b', 'title': 'B updated'},
      {'id': 'task-d', 'title': 'D'},
    ]);
    await TaskCache.deleteTasks(firstUser, ['task-a']);

    final firstCache = await TaskCache.load(firstUser);
    final secondCache = await TaskCache.load(secondUser);
    expect(firstCache?.tasks.map((task) => task['id']), ['task-b', 'task-d']);
    expect(firstCache?.tasks.first['title'], 'B updated');
    expect(secondCache?.tasks.map((task) => task['id']), ['task-c']);
  });

  test('upserts a server page at its local offset without dropping other rows', () async {
    final uid = 'paged-upsert-${DateTime.now().microsecondsSinceEpoch}';
    await TaskCache.save(uid, [
      for (var index = 0; index < 4; index++)
        {'id': 'task-$index', 'title': 'Old $index'},
    ]);

    await TaskCache.upsertTasks(
      uid,
      [
        {'id': 'task-2', 'title': 'Updated 2'},
        {'id': 'task-3', 'title': 'Updated 3'},
      ],
      positionOffset: 2,
    );

    final page = await TaskCache.loadPage(uid, limit: 10);
    expect(page?.tasks.map((task) => task['id']), [
      'task-0',
      'task-1',
      'task-2',
      'task-3',
    ]);
    expect(page?.tasks[2]['title'], 'Updated 2');
  });

  test('marks a cache complete after an empty final server page', () async {
    final uid = 'empty-final-page-${DateTime.now().microsecondsSinceEpoch}';
    await TaskCache.save(uid, [
      {'id': 'task-a', 'title': 'A'},
    ]);
    await TaskCache.upsertTasks(
      uid,
      [
        {'id': 'task-a', 'title': 'A'},
      ],
      positionOffset: 0,
      markIncomplete: true,
    );
    expect((await TaskCache.loadPage(uid))?.isComplete, isFalse);
    await TaskCache.upsertTasks(
      uid,
      [],
      positionOffset: 1,
      markComplete: true,
    );

    final page = await TaskCache.loadPage(uid);
    expect(page?.isComplete, isTrue);
    expect(page?.tasks.map((task) => task['id']), ['task-a']);
  });

  test('migrates the legacy snapshot before applying a partial SQLite update', () async {
    final uid = 'legacy-partial-${DateTime.now().microsecondsSinceEpoch}';
    final legacy = CachedTasks(
      savedAt: DateTime.utc(2026, 11, 22, 10, 30),
      tasks: [
        {'id': 'legacy-task', 'title': 'Legacy task'},
      ],
    );
    SharedPreferences.setMockInitialValues({
      '@alshaeri/tasks-cache/v1/$uid': jsonEncode(legacy.toJson()),
    });

    await TaskCache.upsertTasks(uid, [
      {'id': 'new-task', 'title': 'New synthetic task'},
    ]);

    final restored = await TaskCache.load(uid);
    final preferences = await SharedPreferences.getInstance();
    expect(restored?.tasks.map((task) => task['id']), [
      'legacy-task',
      'new-task',
    ]);
    expect(preferences.getString('@alshaeri/tasks-cache/v1/$uid'), isNull);
  });

  test('saves and pages synthetic cache sizes of 1,000 and 10,000 tasks', () async {
    final suffix = DateTime.now().microsecondsSinceEpoch;
    for (final size in [1000, 10000]) {
      final uid = 'synthetic-$size-$suffix';
      final tasks = List<Map<String, dynamic>>.generate(
        size,
        (index) => {
          'id': 'synthetic-task-$index',
          'title': 'Synthetic task $index',
          'status': index.isEven ? 'new' : 'completed_approved',
        },
      );
      final stopwatch = Stopwatch()..start();
      await TaskCache.save(uid, tasks);
      final saveTime = stopwatch.elapsedMilliseconds;
      final page = await TaskCache.loadPage(uid, offset: size - 25, limit: 25);
      stopwatch.stop();

      expect(page?.totalCount, size);
      expect(page?.tasks, hasLength(25));
      expect(page?.tasks.first['id'], 'synthetic-task-${size - 25}');
      expect(page?.hasMore, isFalse);
      // Timings are diagnostic only; no device-dependent performance threshold.
      // ignore: avoid_print
      print('Synthetic SQLite: $size rows, save ${saveTime}ms, page ${stopwatch.elapsedMilliseconds - saveTime}ms');
    }
  });
}
