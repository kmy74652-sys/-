import 'package:supabase_flutter/supabase_flutter.dart';

import 'offline_queue.dart';
import 'task_cache.dart';

class PermanentDeletionCleanupResult {
  const PermanentDeletionCleanupResult({
    required this.storageCleanupRequested,
    required this.localCleanupComplete,
    required this.deletedTaskIds,
    required this.affectedTaskIds,
  });

  final bool storageCleanupRequested;
  final bool localCleanupComplete;
  final Set<String> deletedTaskIds;
  final Set<String> affectedTaskIds;
}

class _StorageCleanupBatch {
  const _StorageCleanupBatch({
    required this.requested,
    required this.complete,
    required this.deletedTaskIds,
    required this.affectedTaskIds,
  });

  final bool requested;
  final bool complete;
  final Set<String> deletedTaskIds;
  final Set<String> affectedTaskIds;
}

/// Completes local side effects after a successful database deletion RPC.
/// Storage objects are deleted only by the trusted Edge Function; its durable
/// outbox is retried on deletion completion and after each authenticated app start.
class PermanentDeletionCoordinator {
  PermanentDeletionCoordinator._();

  static bool _draining = false;

  static Future<PermanentDeletionCleanupResult> complete({
    required String entityType,
    required String entityId,
    Set<String> knownDeletedTaskIds = const {},
  }) async {
    // The entity pair is intentionally retained in this API so call sites stay
    // explicit. The user's pending-run RPC returns only their own runs; drain
    // them all to also finish earlier retries without touching unrelated users.
    final batch = await _drainPendingRuns();
    final uid = Supabase.instance.client.auth.currentUser?.id;
    return _completeLocal(
      uid: uid,
      storageCleanupRequested: batch.requested,
      storageComplete: batch.complete,
      deletedTaskIds: {...knownDeletedTaskIds, ...batch.deletedTaskIds},
      affectedTaskIds: batch.affectedTaskIds,
    );
  }

  /// Called after session restoration/sign-in to resume only this user's durable
  /// outbox work. It never scans or backfills old attachment rows.
  static Future<PermanentDeletionCleanupResult> retryPending() async {
    final uid = Supabase.instance.client.auth.currentUser?.id;
    if (uid == null || uid.isEmpty) {
      return const PermanentDeletionCleanupResult(
        storageCleanupRequested: false,
        localCleanupComplete: true,
        deletedTaskIds: {},
        affectedTaskIds: {},
      );
    }
    final batch = await _drainPendingRuns();
    return _completeLocal(
      uid: uid,
      storageCleanupRequested: batch.requested,
      storageComplete: batch.complete,
      deletedTaskIds: batch.deletedTaskIds,
      affectedTaskIds: batch.affectedTaskIds,
    );
  }

  static Future<_StorageCleanupBatch> _drainPendingRuns() async {
    final empty = _StorageCleanupBatch(
      requested: false,
      complete: true,
      deletedTaskIds: <String>{},
      affectedTaskIds: <String>{},
    );
    if (_draining) return empty;
    _draining = true;
    final deletedTaskIds = <String>{};
    final affectedTaskIds = <String>{};
    var requested = false;
    var complete = true;
    try {
      final client = Supabase.instance.client;
      final response = await client.rpc('list_pending_permanent_deletion_runs');
      final runs = response is List ? response : const <dynamic>[];
      requested = runs.isNotEmpty;
      for (final raw in runs) {
        if (raw is! Map) {
          complete = false;
          continue;
        }
        final run = Map<String, dynamic>.from(raw);
        deletedTaskIds.addAll(_ids(run['task_ids']));
        affectedTaskIds.addAll(_ids(run['affected_task_ids']));
        final runId = '${run['run_id'] ?? ''}';
        if (runId.isEmpty) {
          complete = false;
          continue;
        }
        var runComplete = false;
        try {
          for (var batch = 0; batch < 10; batch++) {
            final result = await client.functions.invoke(
              'permanent-storage-cleanup',
              body: {'runId': runId},
            );
            if (result.data is! Map) {
              break;
            }
            final data = Map<String, dynamic>.from(result.data as Map);
            deletedTaskIds.addAll(_ids(data['deletedTaskIds']));
            affectedTaskIds.addAll(_ids(data['affectedTaskIds']));
            if (data['storageCleanupComplete'] == true) {
              runComplete = true;
              break;
            }
            final pending = data['pendingObjects'];
            final processed = data['processedObjects'];
            final pendingCount = pending is num ? pending.toInt() : 0;
            final processedCount = processed is num ? processed.toInt() : 0;
            // The Edge Function processes at most 500 jobs per request. Continue
            // only after a full batch; failures are delayed in the durable outbox.
            if (pendingCount == 0 || processedCount < 500) break;
          }
          if (!runComplete) complete = false;
        } catch (_) {
          // The DB deletion is committed; retained outbox jobs remain available
          // for a later authenticated retry and are not silently discarded.
          complete = false;
        }
      }
    } catch (_) {
      complete = false;
    } finally {
      _draining = false;
    }
    return _StorageCleanupBatch(
      requested: requested,
      complete: complete,
      deletedTaskIds: deletedTaskIds,
      affectedTaskIds: affectedTaskIds,
    );
  }

  static Future<PermanentDeletionCleanupResult> _completeLocal({
    required String? uid,
    required bool storageCleanupRequested,
    required bool storageComplete,
    required Set<String> deletedTaskIds,
    required Set<String> affectedTaskIds,
  }) async {
    var localCleanupComplete = storageComplete;
    if (deletedTaskIds.isNotEmpty) {
      try {
        await OfflineQueue.removeTasks(deletedTaskIds);
      } catch (_) {
        localCleanupComplete = false;
      }
      if (uid != null && uid.isNotEmpty) {
        localCleanupComplete =
            await TaskCache.removeTasks(uid, deletedTaskIds) &&
            localCleanupComplete;
      }
    }

    affectedTaskIds.removeAll(deletedTaskIds);
    if (uid != null && uid.isNotEmpty &&
        (affectedTaskIds.isNotEmpty || !storageCleanupRequested)) {
      await TaskCache.invalidate(uid, affectedTaskIds);
    }

    return PermanentDeletionCleanupResult(
      storageCleanupRequested: storageCleanupRequested,
      localCleanupComplete: localCleanupComplete,
      deletedTaskIds: Set.unmodifiable(deletedTaskIds),
      affectedTaskIds: Set.unmodifiable(affectedTaskIds),
    );
  }

  static Set<String> _ids(dynamic value) {
    if (value is! List) return <String>{};
    return value
        .map((item) => item?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet();
  }
}
