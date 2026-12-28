import 'dart:async';
import 'dart:convert';

import 'package:web/web.dart' as web;

import 'app_database_base.dart';

/// Browser `localStorage`-backed implementation of [AppDatabaseBase] so the
/// offline-first architecture runs cleanly on Flutter Web (Chrome) without
/// requiring native SQLite FFI bindings.
class WebAppDatabase implements AppDatabaseBase {
  WebAppDatabase._() {
    _hydrate();
  }

  static const _storageKey = 'edupath_web_store_v1';

  final _changesController = StreamController<void>.broadcast();

  final Map<String, Map<String, Object?>> _courses = {};
  final Map<String, Map<String, Object?>> _lessons = {};
  final Map<String, Map<String, Object?>> _enrollments = {}; // key: course_id
  final Map<String, Map<String, Object?>> _progress = {}; // key: lesson_id
  final Map<String, Map<String, Object?>> _notes = {}; // key: note id
  final Map<String, Map<String, Object?>> _bookmarks = {}; // key: course_id
  final Map<String, Map<String, Object?>> _syncQueue = {}; // key: mutation_id
  final Map<String, String?> _syncMeta = {};
  final Map<String, Map<String, List<int>>> _quizDrafts = {};

  @override
  Stream<void> get changes => _changesController.stream;

  void _hydrate() {
    try {
      final raw = web.window.localStorage.getItem(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw) as Map<String, dynamic>;

      _loadMap(_courses, decoded['courses']);
      _loadMap(_lessons, decoded['lessons']);
      _loadMap(_enrollments, decoded['enrollments']);
      _loadMap(_progress, decoded['progress']);
      _loadMap(_notes, decoded['notes']);
      _loadMap(_bookmarks, decoded['bookmarks']);
      _loadMap(_syncQueue, decoded['syncQueue']);

      final meta = decoded['syncMeta'];
      if (meta is Map<String, dynamic>) {
        meta.forEach((k, v) => _syncMeta[k] = v?.toString());
      }

      final drafts = decoded['quizDrafts'];
      if (drafts is Map<String, dynamic>) {
        drafts.forEach((attemptId, rawAns) {
          if (rawAns is Map<String, dynamic>) {
            _quizDrafts[attemptId] = rawAns.map(
              (k, v) => MapEntry(
                k,
                (v as List).map((e) => (e as num).toInt()).toList(),
              ),
            );
          }
        });
      }
    } catch (_) {
      // Corrupt browser cache starts clean and re-syncs from server.
    }
  }

  void _loadMap(Map<String, Map<String, Object?>> target, Object? source) {
    if (source is! Map<String, dynamic>) return;
    source.forEach((k, v) {
      if (v is Map<String, dynamic>) {
        target[k] = Map<String, Object?>.from(v);
      }
    });
  }

  void _persist() {
    try {
      final snapshot = {
        'courses': _courses,
        'lessons': _lessons,
        'enrollments': _enrollments,
        'progress': _progress,
        'notes': _notes,
        'bookmarks': _bookmarks,
        'syncQueue': _syncQueue,
        'syncMeta': _syncMeta,
        'quizDrafts': _quizDrafts,
      };
      web.window.localStorage.setItem(_storageKey, jsonEncode(snapshot));
    } catch (_) {}
  }

  @override
  void notifyChanges() {
    _persist();
    if (!_changesController.isClosed) {
      _changesController.add(null);
    }
  }

  @override
  Future<void> close() async {
    await _changesController.close();
  }

  @override
  Future<void> clearAllUserData() async {
    _courses.clear();
    _lessons.clear();
    _enrollments.clear();
    _progress.clear();
    _notes.clear();
    _bookmarks.clear();
    _syncQueue.clear();
    _syncMeta.clear();
    _quizDrafts.clear();
    web.window.localStorage.removeItem(_storageKey);
    notifyChanges();
  }

  @override
  Future<String?> getSyncMeta(String key) async => _syncMeta[key];

  @override
  Future<void> setSyncMeta(String key, String? value) async {
    _syncMeta[key] = value;
    _persist();
  }

  @override
  Future<void> applySyncPullBatch({
    required List<Map<String, dynamic>> changes,
    required String cursor,
  }) async {
    for (final change in changes) {
      final entity = change['entity'] as String;
      final id = change['id'] as String;
      final op = change['op'] as String;
      final record = change['record'] as Map<String, dynamic>?;

      if (op == 'delete' || record == null) {
        _deleteEntity(entity, id);
      } else {
        _upsertEntity(entity, record);
      }
    }
    _syncMeta['cursor'] = cursor;
    _syncMeta['last_synced_at'] = DateTime.now().toUtc().toIso8601String();
    notifyChanges();
  }

  @override
  Future<void> applyServerRecord(
    String entity,
    Map<String, dynamic> record,
  ) async {
    _upsertEntity(entity, record);
    notifyChanges();
  }

  void _deleteEntity(String entity, String id) {
    switch (entity) {
      case 'course':
        _courses.remove(id);
      case 'lesson':
        _lessons.remove(id);
      case 'enrollment':
        _enrollments.removeWhere((_, row) => row['id'] == id);
      case 'progress':
        _progress.removeWhere((_, row) => row['id'] == id);
      case 'note':
        _notes.remove(id);
      case 'bookmark':
        _bookmarks.removeWhere((_, row) => row['id'] == id);
    }
  }

  void _upsertEntity(String entity, Map<String, dynamic> record) {
    switch (entity) {
      case 'course':
        _putCourse(record);
      case 'lesson':
        _putLesson(record);
      case 'enrollment':
        _putEnrollment(record);
      case 'progress':
        _putProgress(record);
      case 'note':
        _putNote(record);
      case 'bookmark':
        _putBookmark(record);
    }
  }

  void _putCourse(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc().toIso8601String();
    final id = json['id'] as String;
    _courses[id] = {
      'id': id,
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
    };
  }

  void _putLesson(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc().toIso8601String();
    final id = json['id'] as String;
    _lessons[id] = {
      'id': id,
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
    };
  }

  void _putEnrollment(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc().toIso8601String();
    final courseId = json['courseId'] as String;
    _enrollments[courseId] = {
      'id': json['id'],
      'course_id': courseId,
      'rev': (json['rev'] as num?)?.toInt() ?? 0,
      'created_at': json['createdAt'] ?? now,
      'updated_at': json['updatedAt'] ?? now,
    };
  }

  void _putProgress(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc().toIso8601String();
    final lessonId = json['lessonId'] as String;
    _progress[lessonId] = {
      'id': json['id'] ?? 'local-$lessonId',
      'lesson_id': lessonId,
      'position_seconds': (json['positionSeconds'] as num?)?.toInt() ?? 0,
      'status': json['status'] ?? 'in_progress',
      'rev': (json['rev'] as num?)?.toInt() ?? 0,
      'client_updated_at': json['clientUpdatedAt'] ?? now,
      'updated_at': json['updatedAt'] ?? now,
    };
  }

  void _putNote(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc().toIso8601String();
    final id = json['id'] as String;
    _notes[id] = {
      'id': id,
      'lesson_id': json['lessonId'],
      'body': json['body'] ?? '',
      'at_seconds': (json['atSeconds'] as num?)?.toInt(),
      'rev': (json['rev'] as num?)?.toInt() ?? 0,
      'created_at': json['createdAt'] ?? now,
      'updated_at': json['updatedAt'] ?? now,
    };
  }

  void _putBookmark(Map<String, dynamic> json) {
    final now = DateTime.now().toUtc().toIso8601String();
    final courseId = json['courseId'] as String;
    _bookmarks[courseId] = {
      'id': json['id'] ?? 'local-bm-$courseId',
      'course_id': courseId,
      'rev': (json['rev'] as num?)?.toInt() ?? 0,
      'created_at': json['createdAt'] ?? now,
      'updated_at': json['updatedAt'] ?? now,
    };
  }

  @override
  Future<void> upsertCourse(Map<String, dynamic> json) async {
    _putCourse(json);
    _persist();
  }

  @override
  Future<void> upsertCoursesBatch(List<Map<String, dynamic>> courses) async {
    for (final c in courses) {
      _putCourse(c);
    }
    notifyChanges();
  }

  @override
  Future<void> upsertLesson(Map<String, dynamic> json) async {
    _putLesson(json);
    _persist();
  }

  @override
  Future<void> upsertLessonsBatch(List<Map<String, dynamic>> lessons) async {
    for (final l in lessons) {
      _putLesson(l);
    }
    notifyChanges();
  }

  @override
  Future<void> upsertEnrollment(Map<String, dynamic> json) async {
    _putEnrollment(json);
    _persist();
  }

  @override
  Future<void> deleteEnrollmentByCourse(String courseId) async {
    _enrollments.remove(courseId);
    notifyChanges();
  }

  @override
  Future<void> upsertProgress(Map<String, dynamic> json) async {
    _putProgress(json);
    _persist();
  }

  @override
  Future<void> upsertNote(Map<String, dynamic> json) async {
    _putNote(json);
    _persist();
  }

  @override
  Future<void> deleteNote(String noteId) async {
    _notes.remove(noteId);
    notifyChanges();
  }

  @override
  Future<void> upsertBookmark(Map<String, dynamic> json) async {
    _putBookmark(json);
    _persist();
  }

  @override
  Future<void> deleteBookmarkByCourse(String courseId) async {
    _bookmarks.remove(courseId);
    notifyChanges();
  }

  Map<String, Object?> _hydrateCourseRow(Map<String, Object?> base) {
    final courseId = base['id'] as String;
    final courseLessons =
        _lessons.values.where((l) => l['course_id'] == courseId).toList();
    final completed = courseLessons.where((l) {
      final p = _progress[l['id']];
      return p != null && p['status'] == 'completed';
    }).length;

    return {
      ...base,
      'is_enrolled': _enrollments.containsKey(courseId) ? 1 : 0,
      'is_bookmarked': _bookmarks.containsKey(courseId) ? 1 : 0,
      'local_lesson_count': courseLessons.length,
      'completed_lessons': completed,
      'downloaded_lessons': 0,
    };
  }

  @override
  Future<List<Map<String, Object?>>> queryEnrolledCourses({
    bool downloadedOnly = false,
  }) async {
    if (downloadedOnly) return const [];
    final rows = _courses.values
        .where((c) => _enrollments.containsKey(c['id']))
        .map(_hydrateCourseRow)
        .toList();
    rows.sort((a, b) {
      final enrA = _enrollments[a['id']]?['updated_at']?.toString() ?? '';
      final enrB = _enrollments[b['id']]?['updated_at']?.toString() ?? '';
      return enrB.compareTo(enrA);
    });
    return rows;
  }

  @override
  Future<List<Map<String, Object?>>> queryCatalogCourses({
    String? query,
    String? level,
    bool bookmarkedOnly = false,
  }) async {
    final q = query?.trim().toLowerCase() ?? '';
    final rows = _courses.values.where((c) {
      if (c['status'] != 'published') return false;
      if (level != null && level.isNotEmpty && c['level'] != level) {
        return false;
      }
      if (bookmarkedOnly && !_bookmarks.containsKey(c['id'])) return false;
      if (q.isNotEmpty) {
        final hay =
            '${c['title']} ${c['description']} ${c['category']} ${c['instructor_name']}'
                .toLowerCase();
        if (!hay.contains(q)) return false;
      }
      return true;
    }).map(_hydrateCourseRow).toList();

    rows.sort((a, b) {
      final enrCmp =
          ((b['is_enrolled'] as int?) ?? 0).compareTo((a['is_enrolled'] as int?) ?? 0);
      if (enrCmp != 0) return enrCmp;
      return (b['updated_at']?.toString() ?? '')
          .compareTo(a['updated_at']?.toString() ?? '');
    });
    return rows;
  }

  @override
  Future<Map<String, Object?>?> queryCourseById(String courseId) async {
    final base = _courses[courseId];
    return base == null ? null : _hydrateCourseRow(base);
  }

  @override
  Future<Map<String, Object?>?> queryContinueLearningTarget() async {
    final inProgress = _progress.values.where((p) {
      if (p['status'] == 'completed') return false;
      final lesson = _lessons[p['lesson_id']];
      if (lesson == null) return false;
      return _enrollments.containsKey(lesson['course_id']);
    }).toList();

    if (inProgress.isNotEmpty) {
      inProgress.sort((a, b) => (b['client_updated_at']?.toString() ?? '')
          .compareTo(a['client_updated_at']?.toString() ?? ''));
      final p = inProgress.first;
      final lesson = _lessons[p['lesson_id']]!;
      final course = _courses[lesson['course_id']];
      if (course != null) {
        return {
          'course_id': course['id'],
          'course_title': course['title'],
          'lesson_id': lesson['id'],
          'lesson_title': lesson['title'],
          'lesson_type': lesson['type'],
          'duration_seconds': lesson['duration_seconds'],
          'position_seconds': p['position_seconds'] ?? 0,
          'progress_status': p['status'] ?? 'in_progress',
          'is_downloaded': 0,
        };
      }
    }

    final enrolledCourses = await queryEnrolledCourses();
    for (final course in enrolledCourses) {
      final lessons = await queryLessonsForCourse(course['id']! as String);
      for (final lesson in lessons) {
        if (lesson['progress_status'] != 'completed') {
          return {
            'course_id': course['id'],
            'course_title': course['title'],
            'lesson_id': lesson['id'],
            'lesson_title': lesson['title'],
            'lesson_type': lesson['type'],
            'duration_seconds': lesson['duration_seconds'],
            'position_seconds': lesson['position_seconds'] ?? 0,
            'progress_status': lesson['progress_status'] ?? 'in_progress',
            'is_downloaded': 0,
          };
        }
      }
    }
    return null;
  }

  @override
  Future<bool> isCourseBookmarked(String courseId) async =>
      _bookmarks.containsKey(courseId);

  Map<String, Object?> _hydrateLessonRow(Map<String, Object?> lesson) {
    final p = _progress[lesson['id']];
    return {
      ...lesson,
      'position_seconds': p?['position_seconds'] ?? 0,
      'progress_status': p?['status'] ?? 'not_started',
      'local_path': null,
      'size_bytes': null,
    };
  }

  @override
  Future<List<Map<String, Object?>>> queryLessonsForCourse(
    String courseId,
  ) async {
    final rows = _lessons.values
        .where((l) => l['course_id'] == courseId)
        .map(_hydrateLessonRow)
        .toList();
    rows.sort((a, b) =>
        ((a['position'] as num?)?.toInt() ?? 0)
            .compareTo((b['position'] as num?)?.toInt() ?? 0));
    return rows;
  }

  @override
  Future<Map<String, Object?>?> queryLessonById(String lessonId) async {
    final l = _lessons[lessonId];
    return l == null ? null : _hydrateLessonRow(l);
  }

  @override
  Future<Map<String, Object?>?> queryProgressByLesson(String lessonId) async =>
      _progress[lessonId];

  @override
  Future<List<Map<String, Object?>>> queryNotesForLesson(
    String lessonId,
  ) async {
    final rows =
        _notes.values.where((n) => n['lesson_id'] == lessonId).toList();
    rows.sort((a, b) {
      final atA = (a['at_seconds'] as num?)?.toInt() ?? 9999999;
      final atB = (b['at_seconds'] as num?)?.toInt() ?? 9999999;
      if (atA != atB) return atA.compareTo(atB);
      return (b['created_at']?.toString() ?? '')
          .compareTo(a['created_at']?.toString() ?? '');
    });
    return rows;
  }

  @override
  Future<Map<String, Object?>?> queryNoteById(String noteId) async =>
      _notes[noteId];

  @override
  Future<void> enqueueMutation({
    required String mutationId,
    required String type,
    required String entityId,
    required Map<String, dynamic> payload,
  }) async {
    if (type == 'progress.upsert' || type == 'note.upsert') {
      _syncQueue.removeWhere(
        (_, row) => row['type'] == type && row['entity_id'] == entityId,
      );
    }
    _syncQueue[mutationId] = {
      'mutation_id': mutationId,
      'type': type,
      'entity_id': entityId,
      'payload_json': jsonEncode(payload),
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'retry_count': 0,
      'last_error': null,
    };
    notifyChanges();
  }

  @override
  Future<List<QueuedMutation>> getPendingMutations({int limit = 100}) async {
    final rows = _syncQueue.values.toList()
      ..sort((a, b) => (a['created_at']?.toString() ?? '')
          .compareTo(b['created_at']?.toString() ?? ''));
    return rows.take(limit).map((row) {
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
  Future<int> getPendingMutationCount() async => _syncQueue.length;

  @override
  Future<void> removeMutation(String mutationId) async {
    _syncQueue.remove(mutationId);
    notifyChanges();
  }

  @override
  Future<void> recordMutationError(String mutationId, String error) async {
    final row = _syncQueue[mutationId];
    if (row != null) {
      row['retry_count'] = ((row['retry_count'] as num?)?.toInt() ?? 0) + 1;
      row['last_error'] = error;
      notifyChanges();
    }
  }

  @override
  Future<void> saveDownloadedMedia(DownloadedMedia media) async {}

  @override
  Future<DownloadedMedia?> getDownloadedMedia(String lessonId) async => null;

  @override
  Future<List<DownloadedMedia>> getAllDownloadedMedia() async => const [];

  @override
  Future<void> removeDownloadedMedia(String lessonId) async {}

  @override
  Future<void> clearDownloadedMediaIndex() async {}

  @override
  Future<void> saveQuizDraft({
    required String attemptId,
    required String quizId,
    required Map<String, List<int>> answers,
  }) async {
    _quizDrafts[attemptId] = answers;
    _persist();
  }

  @override
  Future<Map<String, List<int>>?> getQuizDraft(String attemptId) async =>
      _quizDrafts[attemptId];

  @override
  Future<void> deleteQuizDraft(String attemptId) async {
    _quizDrafts.remove(attemptId);
    _persist();
  }
}

Future<AppDatabaseBase> openPlatformDatabase() async => WebAppDatabase._();
Future<AppDatabaseBase> openPlatformInMemoryDatabase() async =>
    WebAppDatabase._();
