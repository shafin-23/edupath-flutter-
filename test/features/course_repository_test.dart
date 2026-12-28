import 'package:edupath/core/media/download_manager.dart';
import 'package:edupath/core/network/api_client.dart';
import 'package:edupath/core/storage/app_database.dart';
import 'package:edupath/features/courses/data/course_repository.dart';
import 'package:edupath/features/lessons/data/lesson_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockApiClient extends Mock implements ApiClient {}

class _MockDownloadManager extends Mock implements DownloadManager {}

void main() {
  late AppDatabase db;
  late CourseRepository courseRepo;
  late LessonRepository lessonRepo;

  setUp(() async {
    db = await AppDatabaseFactory.openInMemory();
    final api = _MockApiClient();
    courseRepo = CourseRepository(db: db, api: api);
    lessonRepo = LessonRepository(
      db: db,
      api: api,
      downloadManager: _MockDownloadManager(),
    );

    await db.upsertCourse({
      'id': 'c1',
      'title': 'Higher Mathematics',
      'description': 'Calculus & Algebra',
      'category': 'Math',
      'level': 'intermediate',
      'status': 'published',
      'thumbnailUrl': null,
      'instructorId': 'i1',
      'instructorName': 'Prof. Rahman',
      'lessonCount': 2,
      'studentCount': 120,
      'price': 0,
      'ratingAverage': 4.9,
      'ratingCount': 25,
      'rev': 1,
      'createdAt': '2026-01-01T00:00:00Z',
      'updatedAt': '2026-01-01T00:00:00Z',
    });

    await db.upsertLesson({
      'id': 'l1',
      'courseId': 'c1',
      'title': 'Limits & Continuity',
      'type': 'video',
      'content': null,
      'mediaId': 'm1',
      'durationSeconds': 600,
      'position': 0,
      'isPreview': true,
      'isLocked': false,
      'rev': 1,
      'createdAt': '2026-01-01T00:00:00Z',
      'updatedAt': '2026-01-01T00:00:00Z',
    });

    await db.upsertLesson({
      'id': 'l2',
      'courseId': 'c1',
      'title': 'Derivatives',
      'type': 'video',
      'content': null,
      'mediaId': 'm2',
      'durationSeconds': 800,
      'position': 1,
      'isPreview': false,
      'isLocked': false,
      'rev': 1,
      'createdAt': '2026-01-01T00:00:00Z',
      'updatedAt': '2026-01-01T00:00:00Z',
    });
  });

  tearDown(() async {
    await db.close();
  });

  test('computes local completion percent, bookmark, and Continue Learning target',
      () async {
    await courseRepo.enrollFreeCourse('c1');
    final bookmarked = await courseRepo.toggleBookmark('c1');
    expect(bookmarked, isTrue);

    await lessonRepo.saveProgress(
      lessonId: 'l1',
      positionSeconds: 600,
      completed: true,
    );
    await lessonRepo.saveProgress(
      lessonId: 'l2',
      positionSeconds: 185,
      completed: false,
    );

    final enrolled = await courseRepo.getEnrolledCourses();
    expect(enrolled.length, 1);
    expect(enrolled.first.isEnrolled, isTrue);
    expect(enrolled.first.isBookmarked, isTrue);
    expect(enrolled.first.completedLessons, 1);
    expect(enrolled.first.completionPercent, 50);

    final resumeTarget = await courseRepo.getContinueLearningTarget();
    expect(resumeTarget, isNotNull);
    expect(resumeTarget!.lessonId, 'l2');
    expect(resumeTarget.positionSeconds, 185);
  });

  test('coalesces rapid progress saves into one pending mutation per lesson',
      () async {
    for (var sec = 10; sec <= 50; sec += 10) {
      await lessonRepo.saveProgress(
        lessonId: 'l1',
        positionSeconds: sec,
        completed: false,
      );
    }

    final pending = await db.getPendingMutations();
    expect(pending.length, 1);
    expect(pending.first.type, 'progress.upsert');
    expect(pending.first.payload['positionSeconds'], 50);
  });
}
