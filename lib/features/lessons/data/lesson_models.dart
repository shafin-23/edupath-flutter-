import 'dart:io';

/// Lesson model combining server metadata, local playback progress, and
/// offline download availability.
class LessonItem {
  const LessonItem({
    required this.id,
    required this.courseId,
    required this.title,
    required this.type,
    required this.position,
    required this.isPreview,
    required this.isLocked,
    required this.rev,
    this.content,
    this.mediaId,
    this.durationSeconds,
    this.positionSeconds = 0,
    this.progressStatus = 'not_started',
    this.localMediaPath,
    this.downloadedBytes,
  });

  final String id;
  final String courseId;
  final String title;
  final String type; // video | audio | article | pdf
  final String? content;
  final String? mediaId;
  final int? durationSeconds;
  final int position;
  final bool isPreview;
  final bool isLocked;
  final int rev;

  final int positionSeconds;
  final String progressStatus; // not_started | in_progress | completed
  final String? localMediaPath;
  final int? downloadedBytes;

  bool get isCompleted => progressStatus == 'completed';
  bool get hasMedia => mediaId != null && mediaId!.isNotEmpty;
  bool get isPlayableMedia => type == 'video' || type == 'audio';
  bool get isDownloaded =>
      localMediaPath != null &&
      localMediaPath!.isNotEmpty &&
      File(localMediaPath!).existsSync();

  String get formattedDuration {
    final secs = durationSeconds;
    if (secs == null || secs <= 0) return '';
    final mins = secs ~/ 60;
    final rem = secs % 60;
    return '${mins}m ${rem.toString().padLeft(2, '0')}s';
  }

  factory LessonItem.fromDbRow(Map<String, Object?> row) {
    return LessonItem(
      id: row['id'] as String,
      courseId: row['course_id'] as String,
      title: row['title'] as String? ?? '',
      type: row['type'] as String? ?? 'video',
      content: row['content'] as String?,
      mediaId: row['media_id'] as String?,
      durationSeconds: (row['duration_seconds'] as num?)?.toInt(),
      position: (row['position'] as num?)?.toInt() ?? 0,
      isPreview: ((row['is_preview'] as num?)?.toInt() ?? 0) == 1,
      isLocked: ((row['is_locked'] as num?)?.toInt() ?? 0) == 1,
      rev: (row['rev'] as num?)?.toInt() ?? 0,
      positionSeconds: (row['position_seconds'] as num?)?.toInt() ?? 0,
      progressStatus: row['progress_status'] as String? ?? 'not_started',
      localMediaPath: row['local_path'] as String?,
      downloadedBytes: (row['size_bytes'] as num?)?.toInt(),
    );
  }
}

/// Signed playback payload returned by `GET /lessons/{id}/playback`.
class PlaybackInfo {
  const PlaybackInfo({
    required this.lessonId,
    required this.kind,
    required this.mimeType,
    required this.sizeBytes,
    required this.url,
    required this.urlExpiresAt,
    required this.resumeAtSeconds,
    this.durationSeconds,
    this.hlsUrl,
  });

  final String lessonId;
  final String kind;
  final String mimeType;
  final int sizeBytes;
  final int? durationSeconds;
  final String url;
  final String? hlsUrl;
  final DateTime urlExpiresAt;
  final int resumeAtSeconds;

  /// Prefers adaptive HLS streaming when available so slow mobile networks
  /// step down bitrate smoothly instead of stalling.
  String get preferredStreamUrl =>
      (hlsUrl != null && hlsUrl!.isNotEmpty) ? hlsUrl! : url;

  bool get isUsingHls => hlsUrl != null && hlsUrl!.isNotEmpty;

  bool get isNearExpiry =>
      DateTime.now().toUtc().isAfter(
        urlExpiresAt.subtract(const Duration(seconds: 45)),
      );

  factory PlaybackInfo.fromJson(Map<String, dynamic> json) {
    return PlaybackInfo(
      lessonId: json['lessonId'] as String,
      kind: json['kind'] as String? ?? 'video',
      mimeType: json['mimeType'] as String? ?? 'video/mp4',
      sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
      durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
      url: json['url'] as String? ?? '',
      hlsUrl: json['hlsUrl'] as String?,
      urlExpiresAt: DateTime.tryParse(json['urlExpiresAt']?.toString() ?? '') ??
          DateTime.now().toUtc().add(const Duration(minutes: 15)),
      resumeAtSeconds: (json['resumeAtSeconds'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Student study note optionally pinned to a specific playback timestamp.
class StudyNote {
  const StudyNote({
    required this.id,
    required this.lessonId,
    required this.body,
    required this.rev,
    required this.createdAt,
    required this.updatedAt,
    this.atSeconds,
  });

  final String id;
  final String lessonId;
  final String body;
  final int? atSeconds;
  final int rev;
  final DateTime createdAt;
  final DateTime updatedAt;

  String? get formattedTimestamp {
    final secs = atSeconds;
    if (secs == null) return null;
    final mins = secs ~/ 60;
    final rem = secs % 60;
    return '${mins.toString().padLeft(2, '0')}:${rem.toString().padLeft(2, '0')}';
  }

  factory StudyNote.fromDbRow(Map<String, Object?> row) {
    return StudyNote(
      id: row['id'] as String,
      lessonId: row['lesson_id'] as String,
      body: row['body'] as String? ?? '',
      atSeconds: (row['at_seconds'] as num?)?.toInt(),
      rev: (row['rev'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(row['created_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
    );
  }
}
