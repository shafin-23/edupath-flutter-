import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers.dart';
import '../data/course_models.dart';
import '../data/course_repository.dart';

final courseRepositoryProvider = Provider<CourseRepository>((ref) {
  return CourseRepository(
    db: ref.watch(appDatabaseProvider),
    api: ref.watch(apiClientProvider),
  );
});

/// Enrolled courses watched reactively from SQLite (`downloadedOnly` filter).
final enrolledCoursesProvider =
    FutureProvider.family<List<CourseItem>, bool>((ref, downloadedOnly) async {
  ref.watch(dbChangesProvider);
  return ref
      .watch(courseRepositoryProvider)
      .getEnrolledCourses(downloadedOnly: downloadedOnly);
});

/// Top "Continue Learning" target recomputed whenever local progress changes.
final continueLearningProvider =
    FutureProvider<ContinueLearningTarget?>((ref) async {
  ref.watch(dbChangesProvider);
  return ref.watch(courseRepositoryProvider).getContinueLearningTarget();
});

class CatalogFilter {
  const CatalogFilter({
    this.query = '',
    this.level,
    this.bookmarkedOnly = false,
  });

  final String query;
  final String? level;
  final bool bookmarkedOnly;

  @override
  bool operator ==(Object other) =>
      other is CatalogFilter &&
      other.query == query &&
      other.level == level &&
      other.bookmarkedOnly == bookmarkedOnly;

  @override
  int get hashCode => Object.hash(query, level, bookmarkedOnly);
}

final catalogCoursesProvider =
    FutureProvider.family<List<CourseItem>, CatalogFilter>((ref, filter) async {
  ref.watch(dbChangesProvider);
  return ref.watch(courseRepositoryProvider).getCatalogCourses(
        query: filter.query,
        level: filter.level,
        bookmarkedOnly: filter.bookmarkedOnly,
      );
});

final courseDetailProvider =
    FutureProvider.family<CourseItem?, String>((ref, courseId) async {
  ref.watch(dbChangesProvider);
  return ref.watch(courseRepositoryProvider).getCourseById(courseId);
});
