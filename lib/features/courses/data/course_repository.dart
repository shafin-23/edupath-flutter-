import 'package:uuid/uuid.dart';

import '../../../core/network/api_client.dart';
import '../../../core/storage/app_database.dart';
import 'course_models.dart';

/// Local-first course repository.
///
/// All reads come directly from SQLite so enrolled courses and bookmarks appear
/// instantly offline. Writes (bookmark, free enrollment) update SQLite first
/// and append a mutation to `sync_queue` so progress is never lost if the
/// network drops mid-action.
class CourseRepository {
  CourseRepository({
    required AppDatabase db,
    required ApiClient api,
  })  : _db = db,
        _api = api;

  final AppDatabase _db;
  final ApiClient _api;
  final _uuid = const Uuid();

  /// Base SELECT that joins normalized tables instead of trusting stale
  /// snapshot flags on the `courses` table (per the API sync specification).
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

  Future<List<CourseItem>> getEnrolledCourses({
    bool downloadedOnly = false,
  }) async {
    final where = downloadedOnly
        ? 'WHERE e.course_id IS NOT NULL AND EXISTS (SELECT 1 FROM lessons l INNER JOIN downloaded_media d ON d.lesson_id = l.id WHERE l.course_id = c.id)'
        : 'WHERE e.course_id IS NOT NULL';

    final rows = await _db.raw.rawQuery('''
      $_courseSelectSql
      $where
      ORDER BY e.updated_at DESC, c.title ASC
    ''');
    return rows.map(CourseItem.fromDbRow).toList();
  }

  Future<List<CourseItem>> getCatalogCourses({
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

    final rows = await _db.raw.rawQuery(
      '''
      $_courseSelectSql
      WHERE ${clauses.join(' AND ')}
      ORDER BY is_enrolled DESC, c.updated_at DESC
      ''',
      args,
    );
    return rows.map(CourseItem.fromDbRow).toList();
  }

  Future<CourseItem?> getCourseById(String courseId) async {
    final rows = await _db.raw.rawQuery(
      '''
      $_courseSelectSql
      WHERE c.id = ?
      LIMIT 1
      ''',
      [courseId],
    );
    if (rows.isEmpty) return null;
    return CourseItem.fromDbRow(rows.first);
  }

  /// Picks the most recently studied unfinished lesson so students can resume
  /// in one tap immediately after opening the app.
  Future<ContinueLearningTarget?> getContinueLearningTarget() async {
    final recentInProgress = await _db.raw.rawQuery('''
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

    if (recentInProgress.isNotEmpty) {
      return _mapContinueTarget(recentInProgress.first);
    }

    // Otherwise fall back to the next uncompleted lesson in the newest enrolled course.
    final nextUnstarted = await _db.raw.rawQuery('''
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

    if (nextUnstarted.isNotEmpty) {
      return _mapContinueTarget(nextUnstarted.first);
    }
    return null;
  }

  ContinueLearningTarget _mapContinueTarget(Map<String, Object?> row) {
    return ContinueLearningTarget(
      courseId: row['course_id'] as String,
      courseTitle: row['course_title'] as String? ?? '',
      lessonId: row['lesson_id'] as String,
      lessonTitle: row['lesson_title'] as String? ?? '',
      lessonType: row['lesson_type'] as String? ?? 'video',
      positionSeconds: (row['position_seconds'] as num?)?.toInt() ?? 0,
      durationSeconds: (row['duration_seconds'] as num?)?.toInt(),
      isCompleted: row['progress_status'] == 'completed',
      isDownloaded: ((row['is_downloaded'] as num?)?.toInt() ?? 0) == 1,
    );
  }

  /// Refreshes the published catalog from REST into SQLite (useful when
  /// searching courses that may not yet have appeared in `/sync/pull`).
  Future<void> refreshCatalogFromServer({
    String? query,
    String? level,
  }) async {
    final res = await _api.getWithMeta(
      '/courses',
      queryParameters: {
        'limit': 50,
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        if (level != null && level.isNotEmpty) 'level': level,
      },
    );

    final items = (res.data as List?) ?? const [];
    await _db.raw.transaction((txn) async {
      for (final raw in items) {
        if (raw is Map<String, dynamic>) {
          await _db.upsertCourse(raw, executor: txn);
        }
      }
    });
    _db.notifyChanges();
  }

  /// Refreshes a single course and its ordered lesson list from the server.
  Future<void> refreshCourseDetails(String courseId) async {
    final results = await Future.wait([
      _api.get<Map<String, dynamic>>('/courses/$courseId'),
      _api.get<List<dynamic>>('/courses/$courseId/lessons'),
    ]);

    final courseJson = results[0] as Map<String, dynamic>;
    final lessonsList = results[1] as List<dynamic>;

    await _db.raw.transaction((txn) async {
      await _db.upsertCourse(courseJson, executor: txn);
      for (final raw in lessonsList) {
        if (raw is Map<String, dynamic>) {
          await _db.upsertLesson(raw, executor: txn);
        }
      }
    });
    _db.notifyChanges();
  }

  /// Optimistically toggles a course bookmark offline and queues sync push.
  Future<bool> toggleBookmark(String courseId) async {
    final existing = await _db.raw.query(
      'bookmarks',
      where: 'course_id = ?',
      whereArgs: [courseId],
      limit: 1,
    );

    final mutationId = _uuid.v4();
    if (existing.isNotEmpty) {
      await _db.deleteBookmarkByCourse(courseId);
      await _db.enqueueMutation(
        mutationId: mutationId,
        type: 'bookmark.delete',
        entityId: courseId,
        payload: {'courseId': courseId},
      );
      return false;
    } else {
      await _db.upsertBookmark({'courseId': courseId});
      await _db.enqueueMutation(
        mutationId: mutationId,
        type: 'bookmark.upsert',
        entityId: courseId,
        payload: {'courseId': courseId},
      );
      return true;
    }
  }

  /// Enrolls in a free course optimistically (works offline via sync outbox).
  Future<void> enrollFreeCourse(String courseId) async {
    final now = DateTime.now().toUtc().toIso8601String();
    await _db.upsertEnrollment({
      'id': 'local-enr-$courseId',
      'courseId': courseId,
      'rev': 0,
      'createdAt': now,
      'updatedAt': now,
    });
    await _db.enqueueMutation(
      mutationId: _uuid.v4(),
      type: 'enrollment.upsert',
      entityId: courseId,
      payload: {'courseId': courseId},
    );
  }
}
