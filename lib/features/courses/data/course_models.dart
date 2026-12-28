/// Course model hydrated from local SQLite with live-computed enrollment,
/// bookmark, progress, and offline download metrics.
class CourseItem {
  const CourseItem({
    required this.id,
    required this.title,
    required this.description,
    required this.category,
    required this.level,
    required this.status,
    required this.instructorId,
    required this.instructorName,
    required this.lessonCount,
    required this.studentCount,
    required this.price,
    required this.ratingCount,
    required this.rev,
    required this.createdAt,
    required this.updatedAt,
    this.thumbnailUrl,
    this.ratingAverage,
    this.isEnrolled = false,
    this.isBookmarked = false,
    this.completedLessons = 0,
    this.localLessonCount = 0,
    this.downloadedLessons = 0,
  });

  final String id;
  final String title;
  final String description;
  final String category;
  final String level;
  final String status;
  final String? thumbnailUrl;
  final String instructorId;
  final String instructorName;
  final int lessonCount;
  final int studentCount;
  final int price;
  final double? ratingAverage;
  final int ratingCount;
  final int rev;
  final DateTime createdAt;
  final DateTime updatedAt;

  // Derived from local `enrollments`, `bookmarks`, `lessons`, `lesson_progress`,
  // and `downloaded_media` tables rather than stale snapshot fields.
  final bool isEnrolled;
  final bool isBookmarked;
  final int completedLessons;
  final int localLessonCount;
  final int downloadedLessons;

  bool get isFree => price <= 0;

  int get effectiveLessonCount =>
      localLessonCount > 0 ? localLessonCount : lessonCount;

  double get completionRatio {
    final total = effectiveLessonCount;
    if (total <= 0) return 0;
    return (completedLessons / total).clamp(0.0, 1.0);
  }

  int get completionPercent => (completionRatio * 100).round();

  String get formattedPrice {
    if (isFree) return 'Free';
    return 'BDT $price';
  }

  factory CourseItem.fromDbRow(Map<String, Object?> row) {
    return CourseItem(
      id: row['id'] as String,
      title: row['title'] as String? ?? '',
      description: row['description'] as String? ?? '',
      category: row['category'] as String? ?? 'General',
      level: row['level'] as String? ?? 'beginner',
      status: row['status'] as String? ?? 'published',
      thumbnailUrl: row['thumbnail_url'] as String?,
      instructorId: row['instructor_id'] as String? ?? '',
      instructorName: row['instructor_name'] as String? ?? '',
      lessonCount: (row['lesson_count'] as num?)?.toInt() ?? 0,
      studentCount: (row['student_count'] as num?)?.toInt() ?? 0,
      price: (row['price'] as num?)?.toInt() ?? 0,
      ratingAverage: (row['rating_average'] as num?)?.toDouble(),
      ratingCount: (row['rating_count'] as num?)?.toInt() ?? 0,
      rev: (row['rev'] as num?)?.toInt() ?? 0,
      createdAt: DateTime.tryParse(row['created_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      updatedAt: DateTime.tryParse(row['updated_at']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      isEnrolled: ((row['is_enrolled'] as num?)?.toInt() ?? 0) == 1,
      isBookmarked: ((row['is_bookmarked'] as num?)?.toInt() ?? 0) == 1,
      completedLessons: (row['completed_lessons'] as num?)?.toInt() ?? 0,
      localLessonCount: (row['local_lesson_count'] as num?)?.toInt() ?? 0,
      downloadedLessons: (row['downloaded_lessons'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The single best lesson to surface in the Home "Continue Learning" card.
class ContinueLearningTarget {
  const ContinueLearningTarget({
    required this.courseId,
    required this.courseTitle,
    required this.lessonId,
    required this.lessonTitle,
    required this.lessonType,
    required this.positionSeconds,
    this.durationSeconds,
    this.isCompleted = false,
    this.isDownloaded = false,
  });

  final String courseId;
  final String courseTitle;
  final String lessonId;
  final String lessonTitle;
  final String lessonType;
  final int positionSeconds;
  final int? durationSeconds;
  final bool isCompleted;
  final bool isDownloaded;

  double get progressRatio {
    if (isCompleted) return 1.0;
    final dur = durationSeconds;
    if (dur == null || dur <= 0) return 0.0;
    return (positionSeconds / dur).clamp(0.0, 1.0);
  }
}
