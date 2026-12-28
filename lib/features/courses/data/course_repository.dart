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

  Future<List<CourseItem>> getEnrolledCourses({
    bool downloadedOnly = false,
  }) async {
    final rows =
        await _db.queryEnrolledCourses(downloadedOnly: downloadedOnly);
    return rows.map(CourseItem.fromDbRow).toList();
  }

  Future<List<CourseItem>> getCatalogCourses({
    String? query,
    String? level,
    bool bookmarkedOnly = false,
  }) async {
    final rows = await _db.queryCatalogCourses(
      query: query,
      level: level,
      bookmarkedOnly: bookmarkedOnly,
    );
    return rows.map(CourseItem.fromDbRow).toList();
  }

  Future<CourseItem?> getCourseById(String courseId) async {
    final row = await _db.queryCourseById(courseId);
    return row == null ? null : CourseItem.fromDbRow(row);
  }

  /// Picks the most recently studied unfinished lesson so students can resume
  /// in one tap immediately after opening the app.
  Future<ContinueLearningTarget?> getContinueLearningTarget() async {
    final row = await _db.queryContinueLearningTarget();
    return row == null ? null : _mapContinueTarget(row);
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

  /// Refreshes the published catalog from REST into local storage.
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

    final items = ((res.data as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    await _db.upsertCoursesBatch(items);
  }

  /// Refreshes a single course and its ordered lesson list from the server.
  Future<void> refreshCourseDetails(String courseId) async {
    final results = await Future.wait([
      _api.get<Map<String, dynamic>>('/courses/$courseId'),
      _api.get<List<dynamic>>('/courses/$courseId/lessons'),
    ]);

    final courseJson = results[0] as Map<String, dynamic>;
    final lessonsList = (results[1] as List<dynamic>)
        .whereType<Map<String, dynamic>>()
        .toList();

    await _db.upsertCourse(courseJson);
    await _db.upsertLessonsBatch(lessonsList);
  }

  /// Optimistically toggles a course bookmark offline and queues sync push.
  Future<bool> toggleBookmark(String courseId) async {
    final bookmarked = await _db.isCourseBookmarked(courseId);

    final mutationId = _uuid.v4();
    if (bookmarked) {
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
