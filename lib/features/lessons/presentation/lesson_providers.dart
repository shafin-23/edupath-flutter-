import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../data/lesson_models.dart';
import '../data/lesson_repository.dart';

final lessonRepositoryProvider = Provider<LessonRepository>((ref) {
  return LessonRepository(
    db: ref.watch(appDatabaseProvider),
    api: ref.watch(apiClientProvider),
    downloadManager: ref.watch(downloadManagerProvider),
  );
});

final courseLessonsProvider =
    FutureProvider.family<List<LessonItem>, String>((ref, courseId) async {
  ref.watch(dbChangesProvider);
  return ref.watch(lessonRepositoryProvider).getLessonsForCourse(courseId);
});

final lessonDetailProvider =
    FutureProvider.family<LessonItem?, String>((ref, lessonId) async {
  ref.watch(dbChangesProvider);
  return ref.watch(lessonRepositoryProvider).getLessonById(lessonId);
});

final lessonNotesProvider =
    FutureProvider.family<List<StudyNote>, String>((ref, lessonId) async {
  ref.watch(dbChangesProvider);
  return ref.watch(lessonRepositoryProvider).getNotesForLesson(lessonId);
});
