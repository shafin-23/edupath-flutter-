import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_common_ffi.dart';

import 'app_database_base.dart';
import 'database_schema.dart';

/// Native SQLite implementation used on Android, iOS, Windows, macOS, Linux,
/// and unit tests.
class SqliteAppDatabase implements AppDatabaseBase {
  SqliteAppDatabase._(this._db);

  final Database _db;
  final _changesController = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changesController.stream;

  Database get raw => _db;

  static const _courseSelectSql = '''
    SELECT
      c.*,
      CASE WHEN e.course_id IS NOT NULL THEN 1 ELSE 0 END AS is_enrolled,
      CASE WHEN b.course_id IS NOT NULL THEN 1 ELSE 0 END AS is_bookmarked,
      (SELECT COUNT(*) FROM lessons l WHERE l.course_id = c.id) AS local_lesson_count,
      (SELECT COUNT(*) FROM lessons l
        INNER JOIN lesson_progress p ON p.lesson_id = l.id
        WHERE l.course_id = c.id AND p.status = 'completed') AS completed_lessons,
      (SELECT COUNT(*) FROM lessons l
        INNER JOIN downloaded_media d ON d.lesson_id = l.id
        WHERE l.course_id = c.id) AS downloaded_lessons
    FROM courses c
    LEFT JOIN enrollments e ON e.course_id = c.id
    LEFT JOIN bookmarks b ON b.course_id = c.id
  ''';

  static const _lessonSelectSql = '''
    SELECT
      l.*,
      COALESCE(p.position_seconds, 0) AS position_seconds,
      COALESCE(p.status, 'not_started') AS progress_status,
      d.local_path,
      d.size_bytes
    FROM lessons l
    LEFT JOIN lesson_progress p ON p.lesson_id = l.id
    LEFT JOIN downloaded_media d ON d.lesson_id = l.id
  ''';

  static Future<SqliteAppDatabase> open() async {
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
    return SqliteAppDatabase._(db);
  }

  static Future<SqliteAppDatabase> openInMemory() async {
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
    return SqliteAppDatabase._(db);
  }

  @override
  void notifyChanges() {
    if (!_changesController.isClosed) {
      _changesController.add(null);
    }
  }

  @override
  Future<void> close() async {
    await _changesController.close();
    await _db.close();
  }

  @override
  Future<void> clearAllUserData() async {
    await _db.transaction((txn) async {
      for (final table in DatabaseSchema.allTables) {
        await txn.delete(table);
      }
    });
    notifyChanges();
  }

  @override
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

  @override
  Future<void> setSyncMeta(String key, String? value) async {
    await _db.insert(
      'sync_meta',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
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

  @override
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
    final table = switch (entity) {
      'course' => 'courses',
      'lesson' => 'lessons',
      'enrollment' => 'enrollments',
      'progress' => 'lesson_progress',
      'note' => 'notes',
      'bookmark' => 'bookmarks',
      _ => null,
    };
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
        await _upsertCourse(db, record);
      case 'lesson':
        await _upsertLesson(db, record);
      case 'enrollment':
        await _upsertEnrollment(db, record);
      case 'progress':
        await _upsertProgress(db, record);
      case 'note':
        await _upsertNote(db, record);
      case 'bookmark':
        await _upsertBookmark(db, record);
    }
  }

  @override
  Future<void> upsertCourse(Map<String, dynamic> json) =>
      _upsertCourse(_db, json);

  @override
  Future<void> upsertCoursesBatch(List<Map<String, dynamic>> courses) async {
    await _db.transaction((txn) async {
      for (final course in courses) {
        await _upsertCourse(txn, course);
      }
    });
    notifyChanges();
  }

  Future<void> _upsertCourse(
    DatabaseExecutor db,
    Map<String, dynamic> json,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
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
        'created_at': json['createdAt'] ?? now,
        'updated_at': json['updatedAt'] ?? now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> upsertLesson(Map<String, dynamic> json) =>
      _upsertLesson(_db, json);

  @override
  Future<void> upsertLessonsBatch(List<Map<String, dynamic>> lessons) async {
    await _db.transaction((txn) async {
      for (final lesson in lessons) {
        await _upsertLesson(txn, lesson);
      }
    });
    notifyChanges();
  }

  Future<void> _upsertLesson(
    DatabaseExecutor db,
    Map<String, dynamic> json,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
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
        'created_at': json['createdAt'] ?? now,
        'updated_at': json['updatedAt'] ?? now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> upsertEnrollment(Map<String, dynamic> json) =>
      _upsertEnrollment(_db, json);

  Future<void> _upsertEnrollment(
    DatabaseExecutor db,
    Map<String, dynamic> json,
  ) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await db.insert(
      'enrollments',
      {
        'id': json['id'],
        'course_id': json['courseId'],
        'rev': (json['rev'] as num?)?.toInt() ?? 0,
        'created_at': json['createdAt'] ?? now,
        'updated_at': json['updatedAt'] ?? now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> deleteEnrollmentByCourse(String courseId) async {
    await _db.delete(
      'enrollments',
      where: 'course_id = ?',
      whereArgs: [courseId],
    );
    notifyChanges();
  }

  @override
  Future<void> upsertProgress(Map<String, dynamic> json) =>
      _upsertProgress(_db, json);

  Future<void> _upsertProgress(
    DatabaseExecutor db,
    Map<String, dynamic> json,
  ) async {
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

  @override
  Future<void> upsertNote(Map<String, dynamic> json) => _upsertNote(_db, json);

  Future<void> _upsertNote(
    DatabaseExecutor db,
    Map<String, dynamic> json,
  ) async {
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

  @override
  Future<void> deleteNote(String noteId) async {
    await _db.delete('notes', where: 'id = ?', whereArgs: [noteId]);
    notifyChanges();
  }

  @override
  Future<void> upsertBookmark(Map<String, dynamic> json) =>
      _upsertBookmark(_db, json);

  Future<void> _upsertBookmark(
    DatabaseExecutor db,
    Map<String, dynamic> json,
  ) async {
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

  @override
  Future<void> deleteBookmarkByCourse(String courseId) async {
    await _db.delete(
      'bookmarks',
      where: 'course_id = ?',
      whereArgs: [courseId],
    );
    notifyChanges();
  }

  // ---------------------------------------------------------------------------
  // Joined read queries
  // ---------------------------------------------------------------------------

  @override
  Future<List<Map<String, Object?>>> queryEnrolledCourses({
    bool downloadedOnly = false,
  }) async {
    final where = downloadedOnly
        ? 'WHERE e.course_id IS NOT NULL AND EXISTS (SELECT 1 FROM lessons l INNER JOIN downloaded_media d ON d.lesson_id = l.id WHERE l.course_id = c.id)'
        : 'WHERE e.course_id IS NOT NULL';

    return _db.rawQuery('''
      $_courseSelectSql
      $where
      ORDER BY e.updated_at DESC, c.title ASC
    ''');
  }

  @override
  Future<List<Map<String, Object?>>> queryCatalogCourses({
    String? query,
    String? level,
    bool bookmarkedOnly = false,
  }) async {
    final clauses = <String>["c.status = 'published'"];
    final args = <Object?>[];

    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim().toLowerCase()}%';
      clauses.add(
        '(LOWER(c.title) LIKE ? OR LOWER(c.description) LIKE ? OR LOWER(c.category) LIKE ? OR LOWER(c.instructor_name) LIKE ?)',
      );
      args.addAll([like, like, like, like]);
    }

    if (level != null && level.isNotEmpty) {
      clauses.add('c.level = ?');
      args.add(level);
    }

    if (bookmarkedOnly) {
      clauses.add('b.course_id IS NOT NULL');
    }

    return _db.rawQuery(
      '''
      $_courseSelectSql
      WHERE ${clauses.join(' AND ')}
      ORDER BY is_enrolled DESC, c.updated_at DESC
      ''',
      args,
    );
  }

  @override
  Future<Map<String, Object?>?> queryCourseById(String courseId) async {
    final rows = await _db.rawQuery(
      '''
      $_courseSelectSql
      WHERE c.id = ?
      LIMIT 1
      ''',
      [courseId],
    );
    return rows.isEmpty ? null : rows.first;
  }

  @override
  Future<Map<String, Object?>?> queryContinueLearningTarget() async {
    final recentInProgress = await _db.rawQuery('''
      SELECT
        c.id AS course_id,
        c.title AS course_title,
        l.id AS lesson_id,
        l.title AS lesson_title,
        l.type AS lesson_type,
        l.duration_seconds,
        p.position_seconds,
        p.status AS progress_status,
        CASE WHEN d.lesson_id IS NOT NULL THEN 1 ELSE 0 END AS is_downloaded
      FROM lesson_progress p
      INNER JOIN lessons l ON l.id = p.lesson_id
      INNER JOIN courses c ON c.id = l.course_id
      INNER JOIN enrollments e ON e.course_id = c.id
      LEFT JOIN downloaded_media d ON d.lesson_id = l.id
      WHERE p.status != 'completed'
      ORDER BY p.client_updated_at DESC, p.updated_at DESC
      LIMIT 1
    ''');
    if (recentInProgress.isNotEmpty) return recentInProgress.first;

    final nextUnstarted = await _db.rawQuery('''
      SELECT
        c.id AS course_id,
        c.title AS course_title,
        l.id AS lesson_id,
        l.title AS lesson_title,
        l.type AS lesson_type,
        l.duration_seconds,
        COALESCE(p.position_seconds, 0) AS position_seconds,
        COALESCE(p.status, 'in_progress') AS progress_status,
        CASE WHEN d.lesson_id IS NOT NULL THEN 1 ELSE 0 END AS is_downloaded
      FROM enrollments e
      INNER JOIN courses c ON c.id = e.course_id
      INNER JOIN lessons l ON l.course_id = c.id
      LEFT JOIN lesson_progress p ON p.lesson_id = l.id
      LEFT JOIN downloaded_media d ON d.lesson_id = l.id
      WHERE p.status IS NULL OR p.status != 'completed'
      ORDER BY e.updated_at DESC, l.position ASC
      LIMIT 1
    ''');
    return nextUnstarted.isEmpty ? null : nextUnstarted.first;
  }

  @override
  Future<bool> isCourseBookmarked(String courseId) async {
    final rows = await _db.query(
      'bookmarks',
      where: 'course_id = ?',
      whereArgs: [courseId],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<List<Map<String, Object?>>> queryLessonsForCourse(
    String courseId,
  ) async {
    return _db.rawQuery(
      '''
      $_lessonSelectSql
      WHERE l.course_id = ?
      ORDER BY l.position ASC
      ''',
      [courseId],
    );
  }

  @override
  Future<Map<String, Object?>?> queryLessonById(String lessonId) async {
    final rows = await _db.rawQuery(
      '''
      $_lessonSelectSql
      WHERE l.id = ?
      LIMIT 1
      ''',
      [lessonId],
    );
    return rows.isEmpty ? null : rows.first;
  }

  @override
  Future<Map<String, Object?>?> queryProgressByLesson(String lessonId) async {
    final rows = await _db.query(
      'lesson_progress',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  @override
  Future<List<Map<String, Object?>>> queryNotesForLesson(
    String lessonId,
  ) async {
    return _db.query(
      'notes',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
      orderBy: 'COALESCE(at_seconds, 9999999) ASC, created_at DESC',
    );
  }

  @override
  Future<Map<String, Object?>?> queryNoteById(String noteId) async {
    final rows = await _db.query(
      'notes',
      where: 'id = ?',
      whereArgs: [noteId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first;
  }

  // ---------------------------------------------------------------------------
  // Outbox Sync Queue
  // ---------------------------------------------------------------------------

  @override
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

  @override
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

  @override
  Future<int> getPendingMutationCount() async {
    final result = await _db.rawQuery('SELECT COUNT(*) AS cnt FROM sync_queue');
    return (result.first['cnt'] as num?)?.toInt() ?? 0;
  }

  @override
  Future<void> removeMutation(String mutationId) async {
    await _db.delete(
      'sync_queue',
      where: 'mutation_id = ?',
      whereArgs: [mutationId],
    );
    notifyChanges();
  }

  @override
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

  @override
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

  @override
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

  @override
  Future<List<DownloadedMedia>> getAllDownloadedMedia() async {
    final rows = await _db.query(
      'downloaded_media',
      orderBy: 'downloaded_at DESC',
    );
    return rows.map(_mapDownloadedMedia).toList();
  }

  @override
  Future<void> removeDownloadedMedia(String lessonId) async {
    await _db.delete(
      'downloaded_media',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
    );
    notifyChanges();
  }

  @override
  Future<void> clearDownloadedMediaIndex() async {
    await _db.delete('downloaded_media');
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
  // Quiz Drafts
  // ---------------------------------------------------------------------------

  @override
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

  @override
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

  @override
  Future<void> deleteQuizDraft(String attemptId) async {
    await _db.delete(
      'quiz_drafts',
      where: 'attempt_id = ?',
      whereArgs: [attemptId],
    );
  }
}

Future<AppDatabaseBase> openPlatformDatabase() => SqliteAppDatabase.open();
Future<AppDatabaseBase> openPlatformInMemoryDatabase() =>
    SqliteAppDatabase.openInMemory();
