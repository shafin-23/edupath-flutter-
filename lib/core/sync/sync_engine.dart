import 'dart:async';

import '../config/app_config.dart';
import '../network/api_client.dart';
import '../network/api_error.dart';
import '../network/connectivity_service.dart';
import '../storage/app_database.dart';
import 'sync_models.dart';

/// Coordinates offline-first synchronization between local SQLite and the API.
///
/// Order of operations:
/// 1. Push queued local mutations via `POST /sync/push` (idempotent by `mutationId`).
/// 2. Pull incremental server changes via `GET /sync/pull?cursor=...` until
///    `hasMore` is false, storing each batch and cursor in one SQLite transaction.
/// 3. Recover automatically from `INVALID_CURSOR` by resetting the cursor and
///    re-pulling a fresh snapshot.
class SyncEngine {
  SyncEngine({
    required AppDatabase db,
    required ApiClient api,
    required ConnectivityService connectivity,
  })  : _db = db,
        _api = api,
        _connectivity = connectivity;

  final AppDatabase _db;
  final ApiClient _api;
  final ConnectivityService _connectivity;

  bool _running = false;
  bool _pendingFollowUp = false;

  Future<SyncRunResult> syncAll() async {
    if (_running) {
      // Remember that another trigger (e.g. WS sync.changed) arrived mid-run.
      _pendingFollowUp = true;
      return const SyncRunResult();
    }

    final online = await _connectivity.checkOnline();
    if (!online) {
      return const SyncRunResult();
    }

    _running = true;
    var totalPushed = 0;
    var totalPulled = 0;
    var totalConflicts = 0;
    final rejectedMessages = <String>[];

    try {
      final pushRes = await _pushQueue();
      totalPushed += pushRes.pushed;
      totalConflicts += pushRes.conflicts;
      rejectedMessages.addAll(pushRes.rejectedMessages);

      totalPulled += await _pullAllPages();
    } finally {
      _running = false;
    }

    if (_pendingFollowUp) {
      _pendingFollowUp = false;
      final followUp = await syncAll();
      return SyncRunResult(
        pushedCount: totalPushed + followUp.pushedCount,
        pulledCount: totalPulled + followUp.pulledCount,
        conflictCount: totalConflicts + followUp.conflictCount,
        rejectedMessages: [...rejectedMessages, ...followUp.rejectedMessages],
      );
    }

    return SyncRunResult(
      pushedCount: totalPushed,
      pulledCount: totalPulled,
      conflictCount: totalConflicts,
      rejectedMessages: rejectedMessages,
    );
  }

  /// Pushes pending outbox mutations in FIFO order in batches up to 100.
  Future<({int pushed, int conflicts, List<String> rejectedMessages})>
      _pushQueue() async {
    var pushed = 0;
    var conflicts = 0;
    final rejectedMessages = <String>[];

    while (true) {
      final batch = await _db.getPendingMutations();
      if (batch.isEmpty) break;

      final response = await _api.post<Map<String, dynamic>>(
        '/sync/push',
        data: {
          'mutations': batch.map((m) => m.toPushJson()).toList(),
        },
        idempotent: true,
      );

      final results = (response['results'] as List?) ?? const [];
      final byId = {for (final m in batch) m.mutationId: m};

      for (final raw in results) {
        if (raw is! Map<String, dynamic>) continue;
        final mutationId = raw['mutationId'] as String?;
        final status = raw['status'] as String?;
        if (mutationId == null || status == null) continue;

        final mutation = byId[mutationId];
        final record = raw['record'] as Map<String, dynamic>?;

        if (status == 'applied') {
          if (record != null && mutation != null) {
            final entity = _entityForMutationType(mutation.type);
            if (entity != null) {
              await _db.applyServerRecord(entity, record);
            }
          }
          await _db.removeMutation(mutationId);
          pushed++;
        } else if (status == 'conflict') {
          // Server has a newer revision; accept the server copy so the student
          // never gets stuck in an endless retry loop.
          if (record != null && mutation != null) {
            final entity = _entityForMutationType(mutation.type);
            if (entity != null) {
              await _db.applyServerRecord(entity, record);
            }
          }
          await _db.removeMutation(mutationId);
          conflicts++;
        } else if (status == 'rejected') {
          final errorObj = raw['error'] as Map<String, dynamic>?;
          final msg =
              errorObj?['message']?.toString() ?? 'Offline change could not be applied.';
          rejectedMessages.add(msg);

          if (mutation != null) {
            await _rollbackRejectedMutation(mutation);
          }
          await _db.removeMutation(mutationId);
        }
      }

      if (batch.length < AppConfig.syncPushBatchLimit) break;
    }

    return (
      pushed: pushed,
      conflicts: conflicts,
      rejectedMessages: rejectedMessages,
    );
  }

  /// Pulls delta pages until `hasMore` is false, recovering cleanly if the
  /// server invalidates an old cursor.
  Future<int> _pullAllPages({bool retriedAfterReset = false}) async {
    var cursor = await _db.getSyncMeta('cursor');
    var totalPulled = 0;

    try {
      while (true) {
        final query = <String, dynamic>{
          'limit': AppConfig.syncPullPageLimit,
          if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
        };

        final data = await _api.get<Map<String, dynamic>>(
          '/sync/pull',
          queryParameters: query,
        );

        final rawChanges = (data['changes'] as List?) ?? const [];
        final changes = rawChanges
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
        final nextCursor = data['cursor'] as String? ?? '';
        final hasMore = data['hasMore'] == true;

        await _db.applySyncPullBatch(changes: changes, cursor: nextCursor);
        totalPulled += changes.length;
        cursor = nextCursor;

        if (!hasMore) break;
      }
      return totalPulled;
    } on ApiException catch (e) {
      if (e.isInvalidCursor && !retriedAfterReset) {
        // Server rejected our cursor; reset and pull a full clean snapshot.
        await _db.setSyncMeta('cursor', null);
        return _pullAllPages(retriedAfterReset: true);
      }
      rethrow;
    }
  }

  Future<void> _rollbackRejectedMutation(QueuedMutation mutation) async {
    switch (mutation.type) {
      case 'enrollment.upsert':
        final courseId = mutation.payload['courseId'] as String?;
        if (courseId != null) {
          await _db.deleteEnrollmentByCourse(courseId);
        }
      case 'bookmark.upsert':
        final courseId = mutation.payload['courseId'] as String?;
        if (courseId != null) {
          await _db.deleteBookmarkByCourse(courseId);
        }
      case 'note.upsert':
        final noteId = mutation.payload['id'] as String?;
        if (noteId != null) {
          await _db.deleteNote(noteId);
        }
      default:
        // Next pull will reconcile any server-authoritative row.
        break;
    }
  }

  String? _entityForMutationType(String type) {
    if (type.startsWith('progress.')) return 'progress';
    if (type.startsWith('note.')) return 'note';
    if (type.startsWith('enrollment.')) return 'enrollment';
    if (type.startsWith('bookmark.')) return 'bookmark';
    return null;
  }
}
