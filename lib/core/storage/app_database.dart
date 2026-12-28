import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'database_schema.dart';

/// Represents one pending offline mutation stored in `sync_queue`.
class QueuedMutation {
  const QueuedMutation({
    required this.mutationId,
    required this.type,
    required this.entityId,
    required this.payload,
    required this.createdAt,
    this.retryCount = 0,
    this.lastError,
  });

  final String mutationId;
  final String type;
  final String entityId;
  final Map<String, dynamic> payload;
  final DateTime createdAt;
  final int retryCount;
  final String? lastError;

  Map<String, dynamic> toPushJson() => {
        'mutationId': mutationId,
        'type': type,
        'data': payload,
      };
}

/// Metadata for a lesson media file saved locally for offline playback.
class DownloadedMedia {
  const DownloadedMedia({
    required this.lessonId,
    required this.mediaId,
    required this.localPath,
    required this.sizeBytes,
    required this.mimeType,
    required this.downloadedAt,
  });

  final String lessonId;
  final String mediaId;
  final String localPath;
  final int sizeBytes;
  final String mimeType;
  final DateTime downloadedAt;

  bool get fileExists => File(localPath).existsSync();
}

/// Local SQLite database acting as the single source of truth for student data.
///
/// Screens read from here instead of directly binding to API responses, so the
/// app remains fast and usable on unstable networks or completely offline.
class AppDatabase {
  AppDatabase._(this._db);

  final Database _db;
  final _changesController = StreamController<void>.broadcast();

  /// Fires whenever synced content, progress, notes, or downloads change.
  Stream<void> get changes => _changesController.stream;

  Database get raw => _db;

  static Future<AppDatabase> open() async {
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
    }

    final dbDir = await getDatabasesPath();
    final dbPath = p.join(dbDir, DatabaseSchema.dbName);

    final db = await openDatabase(
      dbPath,
      version: DatabaseSchema.version,
      onCreate: (database, version) async {
        for (final sql in DatabaseSchema.createStatements) {
          await database.execute(sql);
        }
      },
    );
    return AppDatabase._(db);
  }

  /// Opens an isolated in-memory database for unit tests.
  static Future<AppDatabase> openInMemory() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: DatabaseSchema.version,
        onCreate: (database, version) async {
          for (final sql in DatabaseSchema.createStatements) {
            await database.execute(sql);
          }
        },
      ),
    );
    return AppDatabase._(db);
  }

  void notifyChanges() {
    if (!_changesController.isClosed) {
      _changesController.add(null);
    }
  }

  Future<void> close() async {
    await _changesController.close();
    await _db.close();
  }

  /// Wipes all user-owned data and sync cursors on logout.
  ///
  /// Sync cursors belong strictly to a single user session; leaving stale rows
  /// behind would leak data or corrupt the next account's delta pull.
  Future<void> clearAllUserData() async {
    await _db.transaction((txn) async {
      for (final table in DatabaseSchema.allTables) {
        await txn.delete(table);
      }
    });
    notifyChanges();
  }

  // ---------------------------------------------------------------------------
  // Sync metadata & atomic pull/push helpers
  // ---------------------------------------------------------------------------

  Future<String?> getSyncMeta(String key) async {
    final rows = await _db.query(
      'sync_meta',
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  Future<void> setSyncMeta(String key, String? value) async {
    await _db.insert(
      'sync_meta',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Applies one page of `/sync/pull` changes and saves the returned cursor
  /// atomically so a crash mid-sync never skips or duplicates a cursor window.
  Future<void> applySyncPullBatch({
    required List<Map<String, dynamic>> changes,
    required String cursor,
  }) async {
    await _db.transaction((txn) async {
      for (final change in changes) {
        final entity = change['entity'] as String;
        final id = change['id'] as String;
        final op = change['op'] as String;
        final record = change['record'] as Map<String, dynamic>?;

        if (op == 'delete' || record == null) {
          await _deleteEntity(txn, entity, id);
        } else {
          await _upsertEntity(txn, entity, record);
        }
      }

      await txn.insert(
        'sync_meta',
        {'key': 'cursor', 'value': cursor},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      await txn.insert(
        'sync_meta',
        {
          'key': 'last_synced_at',
          'value': DateTime.now().toUtc().toIso8601String(),
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    notifyChanges();
  }

  Future<void> applyServerRecord(
    String entity,
    Map<String, dynamic> record,
  ) async {
    await _db.transaction((txn) async {
      await _upsertEntity(txn, entity, record);
    });
    notifyChanges();
  }

  Future<void> _deleteEntity(
    DatabaseExecutor db,
    String entity,
    String id,
  ) async {
    final table = _tableForEntity(entity);
    if (table == null) return;
    await db.delete(table, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> _upsertEntity(
    DatabaseExecutor db,
    String entity,
    Map<String, dynamic> record,
  ) async {
    switch (entity) {
      case 'course':
        await upsertCourse(record, executor: db);
      case 'lesson':
        await upsertLesson(record, executor: db);
      case 'enrollment':
        await upsertEnrollment(record, executor: db);
      case 'progress':
        await upsertProgress(record, executor: db);
      case 'note':
        await upsertNote(record, executor: db);
      case 'bookmark':
        await upsertBookmark(record, executor: db);
    }
  }

  String? _tableForEntity(String entity) {
    switch (entity) {
      case 'course':
        return 'courses';
      case 'lesson':
        return 'lessons';
      case 'enrollment':
        return 'enrollments';
      case 'progress':
        return 'lesson_progress';
      case 'note':
        return 'notes';
      case 'bookmark':
        return 'bookmarks';
      default:
        return null;
    }
  }

  // ---------------------------------------------------------------------------
  // Entity upserts (used by both sync pull and direct API refreshes)
  // ---------------------------------------------------------------------------

  Future<void> upsertCourse(
    Map<String, dynamic> json, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _db;
    await db.insert(
      'courses',
      {
        'id': json['id'],
        'title': json['title'] ?? '',
        'description': json['description'] ?? '',
        'category': json['category'] ?? 'General',
        'level': json['level'] ?? 'beginner',
        'status': json['status'] ?? 'published',
        'thumbnail_url': json['thumbnailUrl'],
        'instructor_id': json['instructorId'] ?? '',
        'instructor_name': json['instructorName'] ?? '',
        'lesson_count': (json['lessonCount'] as num?)?.toInt() ?? 0,
        'student_count': (json['studentCount'] as num?)?.toInt() ?? 0,
        'price': (json['price'] as num?)?.toInt() ?? 0,
        'rating_average': (json['ratingAverage'] as num?)?.toDouble(),
        'rating_count': (json['ratingCount'] as num?)?.toInt() ?? 0,
        'rev': (json['rev'] as num?)?.toInt() ?? 0,
        'created_at': json['createdAt'] ?? DateTime.now().toUtc().toIso8601String(),
        'updated_at': json['updatedAt'] ?? DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertLesson(
    Map<String, dynamic> json, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _db;
    await db.insert(
      'lessons',
      {
        'id': json['id'],
        'course_id': json['courseId'],
        'title': json['title'] ?? '',
        'type': json['type'] ?? 'video',
        'content': json['content'],
        'media_id': json['mediaId'],
        'duration_seconds': (json['durationSeconds'] as num?)?.toInt(),
        'position': (json['position'] as num?)?.toInt() ?? 0,
        'is_preview': (json['isPreview'] == true || json['isPreview'] == 1) ? 1 : 0,
        'is_locked': (json['isLocked'] == true || json['isLocked'] == 1) ? 1 : 0,
        'rev': (json['rev'] as num?)?.toInt() ?? 0,
        'created_at': json['createdAt'] ?? DateTime.now().toUtc().toIso8601String(),
        'updated_at': json['updatedAt'] ?? DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertEnrollment(
    Map<String, dynamic> json, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _db;
    await db.insert(
      'enrollments',
      {
        'id': json['id'],
        'course_id': json['courseId'],
        'rev': (json['rev'] as num?)?.toInt() ?? 0,
        'created_at': json['createdAt'] ?? DateTime.now().toUtc().toIso8601String(),
        'updated_at': json['updatedAt'] ?? DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteEnrollmentByCourse(String courseId) async {
    await _db.delete(
      'enrollments',
      where: 'course_id = ?',
      whereArgs: [courseId],
    );
    notifyChanges();
  }

  Future<void> upsertProgress(
    Map<String, dynamic> json, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _db;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'lesson_progress',
      {
        'id': json['id'] ?? 'local-${json['lessonId']}',
        'lesson_id': json['lessonId'],
        'position_seconds': (json['positionSeconds'] as num?)?.toInt() ?? 0,
        'status': json['status'] ?? 'in_progress',
        'rev': (json['rev'] as num?)?.toInt() ?? 0,
        'client_updated_at': json['clientUpdatedAt'] ?? now,
        'updated_at': json['updatedAt'] ?? now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertNote(
    Map<String, dynamic> json, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _db;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'notes',
      {
        'id': json['id'],
        'lesson_id': json['lessonId'],
        'body': json['body'] ?? '',
        'at_seconds': (json['atSeconds'] as num?)?.toInt(),
        'rev': (json['rev'] as num?)?.toInt() ?? 0,
        'created_at': json['createdAt'] ?? now,
        'updated_at': json['updatedAt'] ?? now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteNote(String noteId) async {
    await _db.delete('notes', where: 'id = ?', whereArgs: [noteId]);
    notifyChanges();
  }

  Future<void> upsertBookmark(
    Map<String, dynamic> json, {
    DatabaseExecutor? executor,
  }) async {
    final db = executor ?? _db;
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'bookmarks',
      {
        'id': json['id'] ?? 'local-bm-${json['courseId']}',
        'course_id': json['courseId'],
        'rev': (json['rev'] as num?)?.toInt() ?? 0,
        'created_at': json['createdAt'] ?? now,
        'updated_at': json['updatedAt'] ?? now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> deleteBookmarkByCourse(String courseId) async {
    await _db.delete(
      'bookmarks',
      where: 'course_id = ?',
      whereArgs: [courseId],
    );
    notifyChanges();
  }

  // ---------------------------------------------------------------------------
  // Outbox Sync Queue
  // ---------------------------------------------------------------------------

  /// Enqueues an offline mutation, coalescing redundant updates for the same
  /// `(type, entityId)` pair (e.g. rapid video scrubber seeks) so we don't
  /// flood `/sync/push` with stale intermediate positions.
  Future<void> enqueueMutation({
    required String mutationId,
    required String type,
    required String entityId,
    required Map<String, dynamic> payload,
  }) async {
    await _db.transaction((txn) async {
      if (type == 'progress.upsert' || type == 'note.upsert') {
        await txn.delete(
          'sync_queue',
          where: 'type = ? AND entity_id = ?',
          whereArgs: [type, entityId],
        );
      }

      await txn.insert(
        'sync_queue',
        {
          'mutation_id': mutationId,
          'type': type,
          'entity_id': entityId,
          'payload_json': jsonEncode(payload),
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'retry_count': 0,
          'last_error': null,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    notifyChanges();
  }

  Future<List<QueuedMutation>> getPendingMutations({int limit = 100}) async {
    final rows = await _db.query(
      'sync_queue',
      orderBy: 'created_at ASC',
      limit: limit,
    );
    return rows.map((row) {
      return QueuedMutation(
        mutationId: row['mutation_id'] as String,
        type: row['type'] as String,
        entityId: row['entity_id'] as String,
        payload: jsonDecode(row['payload_json'] as String)
            as Map<String, dynamic>,
        createdAt: DateTime.parse(row['created_at'] as String),
        retryCount: (row['retry_count'] as num?)?.toInt() ?? 0,
        lastError: row['last_error'] as String?,
      );
    }).toList();
  }

  Future<int> getPendingMutationCount() async {
    final result = await _db.rawQuery('SELECT COUNT(*) AS cnt FROM sync_queue');
    return (result.first['cnt'] as num?)?.toInt() ?? 0;
  }

  Future<void> removeMutation(String mutationId) async {
    await _db.delete(
      'sync_queue',
      where: 'mutation_id = ?',
      whereArgs: [mutationId],
    );
    notifyChanges();
  }

  Future<void> recordMutationError(String mutationId, String error) async {
    await _db.rawUpdate(
      'UPDATE sync_queue SET retry_count = retry_count + 1, last_error = ? WHERE mutation_id = ?',
      [error, mutationId],
    );
    notifyChanges();
  }

  // ---------------------------------------------------------------------------
  // Offline Downloaded Media Index
  // ---------------------------------------------------------------------------

  Future<void> saveDownloadedMedia(DownloadedMedia media) async {
    await _db.insert(
      'downloaded_media',
      {
        'lesson_id': media.lessonId,
        'media_id': media.mediaId,
        'local_path': media.localPath,
        'size_bytes': media.sizeBytes,
        'mime_type': media.mimeType,
        'downloaded_at': media.downloadedAt.toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    notifyChanges();
  }

  Future<DownloadedMedia?> getDownloadedMedia(String lessonId) async {
    final rows = await _db.query(
      'downloaded_media',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _mapDownloadedMedia(rows.first);
  }

  Future<List<DownloadedMedia>> getAllDownloadedMedia() async {
    final rows = await _db.query(
      'downloaded_media',
      orderBy: 'downloaded_at DESC',
    );
    return rows.map(_mapDownloadedMedia).toList();
  }

  Future<void> removeDownloadedMedia(String lessonId) async {
    await _db.delete(
      'downloaded_media',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
    );
    notifyChanges();
  }

  DownloadedMedia _mapDownloadedMedia(Map<String, Object?> row) {
    return DownloadedMedia(
      lessonId: row['lesson_id'] as String,
      mediaId: row['media_id'] as String,
      localPath: row['local_path'] as String,
      sizeBytes: (row['size_bytes'] as num?)?.toInt() ?? 0,
      mimeType: row['mime_type'] as String,
      downloadedAt: DateTime.parse(row['downloaded_at'] as String),
    );
  }

  // ---------------------------------------------------------------------------
  // Local Quiz Drafts (interruption & connectivity drop backup)
  // ---------------------------------------------------------------------------

  Future<void> saveQuizDraft({
    required String attemptId,
    required String quizId,
    required Map<String, List<int>> answers,
  }) async {
    await _db.insert(
      'quiz_drafts',
      {
        'attempt_id': attemptId,
        'quiz_id': quizId,
        'answers_json': jsonEncode(answers),
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, List<int>>?> getQuizDraft(String attemptId) async {
    final rows = await _db.query(
      'quiz_drafts',
      where: 'attempt_id = ?',
      whereArgs: [attemptId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final decoded =
        jsonDecode(rows.first['answers_json'] as String) as Map<String, dynamic>;
    return decoded.map(
      (k, v) => MapEntry(k, (v as List).map((e) => (e as num).toInt()).toList()),
    );
  }

  Future<void> deleteQuizDraft(String attemptId) async {
    await _db.delete(
      'quiz_drafts',
      where: 'attempt_id = ?',
      whereArgs: [attemptId],
    );
  }
}
