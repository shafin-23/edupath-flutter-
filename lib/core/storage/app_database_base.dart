import '../media/file_support.dart';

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

  bool get fileExists => localFileExists(localPath);
}

/// Local storage interface acting as the single source of truth across
/// mobile/desktop (SQLite) and Web (browser localStorage-backed store).
abstract class AppDatabaseBase {
  Stream<void> get changes;
  void notifyChanges();
  Future<void> close();
  Future<void> clearAllUserData();

  // Sync metadata & atomic sync batch application
  Future<String?> getSyncMeta(String key);
  Future<void> setSyncMeta(String key, String? value);
  Future<void> applySyncPullBatch({
    required List<Map<String, dynamic>> changes,
    required String cursor,
  });
  Future<void> applyServerRecord(String entity, Map<String, dynamic> record);

  // Entity mutations
  Future<void> upsertCourse(Map<String, dynamic> json);
  Future<void> upsertCoursesBatch(List<Map<String, dynamic>> courses);
  Future<void> upsertLesson(Map<String, dynamic> json);
  Future<void> upsertLessonsBatch(List<Map<String, dynamic>> lessons);
  Future<void> upsertEnrollment(Map<String, dynamic> json);
  Future<void> deleteEnrollmentByCourse(String courseId);
  Future<void> upsertProgress(Map<String, dynamic> json);
  Future<void> upsertNote(Map<String, dynamic> json);
  Future<void> deleteNote(String noteId);
  Future<void> upsertBookmark(Map<String, dynamic> json);
  Future<void> deleteBookmarkByCourse(String courseId);

  // Joined read queries used by feature repositories
  Future<List<Map<String, Object?>>> queryEnrolledCourses({
    bool downloadedOnly = false,
  });
  Future<List<Map<String, Object?>>> queryCatalogCourses({
    String? query,
    String? level,
    bool bookmarkedOnly = false,
  });
  Future<Map<String, Object?>?> queryCourseById(String courseId);
  Future<Map<String, Object?>?> queryContinueLearningTarget();
  Future<bool> isCourseBookmarked(String courseId);

  Future<List<Map<String, Object?>>> queryLessonsForCourse(String courseId);
  Future<Map<String, Object?>?> queryLessonById(String lessonId);
  Future<Map<String, Object?>?> queryProgressByLesson(String lessonId);
  Future<List<Map<String, Object?>>> queryNotesForLesson(String lessonId);
  Future<Map<String, Object?>?> queryNoteById(String noteId);

  // Outbox Sync Queue
  Future<void> enqueueMutation({
    required String mutationId,
    required String type,
    required String entityId,
    required Map<String, dynamic> payload,
  });
  Future<List<QueuedMutation>> getPendingMutations({int limit = 100});
  Future<int> getPendingMutationCount();
  Future<void> removeMutation(String mutationId);
  Future<void> recordMutationError(String mutationId, String error);

  // Offline Downloaded Media Index
  Future<void> saveDownloadedMedia(DownloadedMedia media);
  Future<DownloadedMedia?> getDownloadedMedia(String lessonId);
  Future<List<DownloadedMedia>> getAllDownloadedMedia();
  Future<void> removeDownloadedMedia(String lessonId);
  Future<void> clearDownloadedMediaIndex();

  // Quiz Drafts
  Future<void> saveQuizDraft({
    required String attemptId,
    required String quizId,
    required Map<String, List<int>> answers,
  });
  Future<Map<String, List<int>>?> getQuizDraft(String attemptId);
  Future<void> deleteQuizDraft(String attemptId);
}
