import 'package:uuid/uuid.dart';

import '../../../core/media/download_manager.dart';
import '../../../core/network/api_client.dart';
import '../../../core/storage/app_database.dart';
import 'lesson_models.dart';

/// Local-first repository for lessons, playback resume, offline media downloads,
/// and timestamped study notes.
class LessonRepository {
  LessonRepository({
    required AppDatabase db,
    required ApiClient api,
    required DownloadManager downloadManager,
  })  : _db = db,
        _api = api,
        _downloadManager = downloadManager;

  final AppDatabase _db;
  final ApiClient _api;
  final DownloadManager _downloadManager;
  final _uuid = const Uuid();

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

  Future<List<LessonItem>> getLessonsForCourse(String courseId) async {
    final rows = await _db.raw.rawQuery(
      '''
      $_lessonSelectSql
      WHERE l.course_id = ?
      ORDER BY l.position ASC
      ''',
      [courseId],
    );
    return rows.map(LessonItem.fromDbRow).toList();
  }

  Future<LessonItem?> getLessonById(String lessonId) async {
    final rows = await _db.raw.rawQuery(
      '''
      $_lessonSelectSql
      WHERE l.id = ?
      LIMIT 1
      ''',
      [lessonId],
    );
    if (rows.isEmpty) return null;
    return LessonItem.fromDbRow(rows.first);
  }

  Future<void> refreshLesson(String lessonId) async {
    final data = await _api.get<Map<String, dynamic>>('/lessons/$lessonId');
    await _db.upsertLesson(data);
    _db.notifyChanges();
  }

  Future<PlaybackInfo> fetchPlaybackInfo(String lessonId) async {
    final data =
        await _api.get<Map<String, dynamic>>('/lessons/$lessonId/playback');
    return PlaybackInfo.fromJson(data);
  }

  /// Persists playback position and completion locally first, then queues an
  /// idempotent `progress.upsert` mutation for `/sync/push`.
  Future<void> saveProgress({
    required String lessonId,
    required int positionSeconds,
    required bool completed,
  }) async {
    final existing = await _db.raw.query(
      'lesson_progress',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
      limit: 1,
    );

    final alreadyCompleted =
        existing.isNotEmpty && existing.first['status'] == 'completed';
    final effectiveCompleted = completed || alreadyCompleted;
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.upsertProgress({
      'id': existing.isNotEmpty
          ? existing.first['id']
          : 'local-prog-$lessonId',
      'lessonId': lessonId,
      'positionSeconds': positionSeconds,
      'status': effectiveCompleted ? 'completed' : 'in_progress',
      'rev': existing.isNotEmpty ? existing.first['rev'] : 0,
      'clientUpdatedAt': now,
      'updatedAt': now,
    });

    await _db.enqueueMutation(
      mutationId: _uuid.v4(),
      type: 'progress.upsert',
      entityId: lessonId,
      payload: {
        'lessonId': lessonId,
        'positionSeconds': positionSeconds,
        'completed': effectiveCompleted,
        'clientUpdatedAt': now,
      },
    );
  }

  /// Downloads a lesson's media file for true offline playback.
  Future<DownloadedMedia> downloadLesson(LessonItem lesson) async {
    final playback = await fetchPlaybackInfo(lesson.id);
    return _downloadManager.downloadLesson(
      lessonId: lesson.id,
      mediaId: lesson.mediaId ?? lesson.id,
      mimeType: playback.mimeType,
      directUrl: playback.url,
    );
  }

  Future<void> removeDownload(String lessonId) {
    return _downloadManager.deleteDownloadedLesson(lessonId);
  }

  // ---------------------------------------------------------------------------
  // Offline-first timestamped study notes
  // ---------------------------------------------------------------------------

  Future<List<StudyNote>> getNotesForLesson(String lessonId) async {
    final rows = await _db.raw.query(
      'notes',
      where: 'lesson_id = ?',
      whereArgs: [lessonId],
      orderBy: 'COALESCE(at_seconds, 9999999) ASC, created_at DESC',
    );
    return rows.map(StudyNote.fromDbRow).toList();
  }

  Future<StudyNote> saveNote({
    required String lessonId,
    required String body,
    int? atSeconds,
    String? existingId,
  }) async {
    final noteId = existingId ?? _uuid.v4();
    final now = DateTime.now().toUtc().toIso8601String();

    await _db.upsertNote({
      'id': noteId,
      'lessonId': lessonId,
      'body': body.trim(),
      'atSeconds': atSeconds,
      'rev': 0,
      'createdAt': now,
      'updatedAt': now,
    });

    await _db.enqueueMutation(
      mutationId: _uuid.v4(),
      type: 'note.upsert',
      entityId: noteId,
      payload: {
        'id': noteId,
        'lessonId': lessonId,
        'body': body.trim(),
        'atSeconds': ?atSeconds,
      },
    );

    final rows = await _db.raw.query(
      'notes',
      where: 'id = ?',
      whereArgs: [noteId],
      limit: 1,
    );
    return StudyNote.fromDbRow(rows.first);
  }

  Future<void> deleteNote(String noteId) async {
    await _db.deleteNote(noteId);
    await _db.enqueueMutation(
      mutationId: _uuid.v4(),
      type: 'note.delete',
      entityId: noteId,
      payload: {'id': noteId},
    );
  }
}
