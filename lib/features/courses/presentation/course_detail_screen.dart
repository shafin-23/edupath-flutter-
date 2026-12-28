import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_error.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../../lessons/data/lesson_models.dart';
import '../../lessons/presentation/lesson_providers.dart';
import '../../payments/presentation/checkout_sheet.dart';
import '../../quizzes/data/quiz_models.dart';
import '../../quizzes/data/quiz_repository.dart';
import '../data/course_models.dart';
import 'course_providers.dart';

/// Unified study hub for a single course: syllabus, offline lesson downloads,
/// completion progress, enrollment/checkout, and practice quizzes.
class CourseDetailScreen extends ConsumerStatefulWidget {
  const CourseDetailScreen({super.key, required this.courseId});

  final String courseId;

  @override
  ConsumerState<CourseDetailScreen> createState() => _CourseDetailScreenState();
}

class _CourseDetailScreenState extends ConsumerState<CourseDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  bool _enrolling = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    Future.microtask(_refreshInBackground);
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _refreshInBackground() async {
    final online = await ref.read(connectivityServiceProvider).checkOnline();
    if (!online) return;
    try {
      await ref
          .read(courseRepositoryProvider)
          .refreshCourseDetails(widget.courseId);
    } catch (_) {
      // Local SQLite data remains visible if background refresh fails.
    }
  }

  Future<void> _handleEnroll(CourseItem course) async {
    if (_enrolling) return;

    if (!course.isFree) {
      final online = await ref.read(connectivityServiceProvider).checkOnline();
      if (!online) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Connect to the internet to purchase this course.'),
          ),
        );
        return;
      }

      if (!mounted) return;
      final paid = await showModalBottomSheet<bool>(
        context: context,
        isScrollControlled: true,
        builder: (_) => CheckoutSheet(course: course),
      );
      if (paid == true && mounted) {
        await _refreshInBackground();
        ref.invalidate(courseQuizzesProvider(widget.courseId));
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Course unlocked! You can start studying now.'),
          ),
        );
      }
      return;
    }

    setState(() => _enrolling = true);
    try {
      await ref.read(courseRepositoryProvider).enrollFreeCourse(course.id);
      ref.read(syncControllerProvider.notifier).scheduleSync();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Enrolled! Your lessons are ready to start.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _enrolling = false);
    }
  }

  Future<void> _downloadLesson(LessonItem lesson) async {
    try {
      await ref.read(lessonRepositoryProvider).downloadLesson(lesson);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('"${lesson.title}" saved for offline study.')),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.userMessage)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final courseAsync = ref.watch(courseDetailProvider(widget.courseId));
    final lessonsAsync = ref.watch(courseLessonsProvider(widget.courseId));
    final downloadMap = ref.watch(downloadProgressProvider).value ?? const {};

    return Scaffold(
      appBar: AppBar(
        title: Text(courseAsync.value?.title ?? 'Course'),
        actions: [
          if (courseAsync.value case final course?)
            IconButton(
              tooltip:
                  course.isBookmarked ? 'Remove bookmark' : 'Save course',
              onPressed: () async {
                await ref
                    .read(courseRepositoryProvider)
                    .toggleBookmark(course.id);
                ref.read(syncControllerProvider.notifier).scheduleSync();
              },
              icon: Icon(
                course.isBookmarked
                    ? Icons.bookmark_rounded
                    : Icons.bookmark_border_rounded,
                color: course.isBookmarked ? AppTheme.primary : null,
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Expanded(
            child: courseAsync.when(
              skipLoadingOnReload: true,
              skipLoadingOnRefresh: true,
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorStateView(
                message: err.toString(),
                onRetry: _refreshInBackground,
              ),
              data: (course) {
                if (course == null) {
                  return ErrorStateView(
                    message: 'Course details are not cached yet.',
                    onRetry: _refreshInBackground,
                  );
                }

                return NestedScrollView(
                  headerSliverBuilder: (_, _) => [
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
                        child: _CourseHeaderCard(
                          course: course,
                          enrolling: _enrolling,
                          onEnroll: () => _handleEnroll(course),
                        ),
                      ),
                    ),
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _TabHeaderDelegate(
                        TabBar(
                          controller: _tabController,
                          labelColor: AppTheme.primary,
                          unselectedLabelColor: AppTheme.textSecondary,
                          indicatorColor: AppTheme.primary,
                          tabs: const [
                            Tab(text: 'Lessons'),
                            Tab(text: 'Quizzes'),
                          ],
                        ),
                      ),
                    ),
                  ],
                  body: TabBarView(
                    controller: _tabController,
                    children: [
                      _LessonsTab(
                        course: course,
                        lessonsAsync: lessonsAsync,
                        downloadMap: downloadMap,
                        onOpenLesson: (lesson) {
                          if (lesson.isLocked && !course.isEnrolled) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                  'Enroll in this course to unlock this lesson.',
                                ),
                              ),
                            );
                            return;
                          }
                          context.push(
                            '/courses/${course.id}/lessons/${lesson.id}',
                          );
                        },
                        onDownload: _downloadLesson,
                        onRemoveDownload: (lessonId) => ref
                            .read(lessonRepositoryProvider)
                            .removeDownload(lessonId),
                        onRetry: _refreshInBackground,
                      ),
                      _QuizzesTab(
                        course: course,
                        onStartQuiz: (quiz) => context.push(
                          '/courses/${course.id}/quizzes/${quiz.id}',
                          extra: quiz.title,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _CourseHeaderCard extends StatelessWidget {
  const _CourseHeaderCard({
    required this.course,
    required this.enrolling,
    required this.onEnroll,
  });

  final CourseItem course;
  final bool enrolling;
  final VoidCallback onEnroll;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${course.category} • ${course.level.toUpperCase()}',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppTheme.secondary,
                letterSpacing: 0.4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              course.title,
              style: const TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'By ${course.instructorName.isNotEmpty ? course.instructorName : 'EduPath Faculty'}',
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
              ),
            ),
            if (course.description.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                course.description,
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppTheme.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
            const SizedBox(height: 14),
            if (course.isEnrolled) ...[
              Row(
                children: [
                  Text(
                    'Progress: ${course.completedLessons}/${course.effectiveLessonCount} lessons',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${course.completionPercent}%',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.secondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: course.completionRatio,
                  minHeight: 7,
                  backgroundColor: AppTheme.border,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppTheme.secondary,
                  ),
                ),
              ),
            ] else
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: enrolling ? null : onEnroll,
                  child: Text(
                    course.isFree
                        ? 'Enroll for free'
                        : 'Enroll now • ${course.formattedPrice}',
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _LessonsTab extends StatelessWidget {
  const _LessonsTab({
    required this.course,
    required this.lessonsAsync,
    required this.downloadMap,
    required this.onOpenLesson,
    required this.onDownload,
    required this.onRemoveDownload,
    required this.onRetry,
  });

  final CourseItem course;
  final AsyncValue<List<LessonItem>> lessonsAsync;
  final Map<String, double> downloadMap;
  final ValueChanged<LessonItem> onOpenLesson;
  final ValueChanged<LessonItem> onDownload;
  final ValueChanged<String> onRemoveDownload;
  final VoidCallback onRetry;

  IconData _iconForType(String type) {
    switch (type) {
      case 'audio':
        return Icons.headphones_rounded;
      case 'article':
        return Icons.article_outlined;
      case 'pdf':
        return Icons.picture_as_pdf_outlined;
      default:
        return Icons.play_circle_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    return lessonsAsync.when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => ErrorStateView(
        message: err.toString(),
        onRetry: onRetry,
      ),
      data: (lessons) {
        if (lessons.isEmpty) {
          return const EmptyStateView(
            icon: Icons.play_lesson_outlined,
            title: 'No lessons loaded yet',
            subtitle: 'Connect to the internet once to sync this course syllabus.',
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          itemCount: lessons.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, index) {
            final lesson = lessons[index];
            final locked = lesson.isLocked && !course.isEnrolled;
            final progress = downloadMap[lesson.id];

            return Card(
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 6,
                ),
                onTap: () => onOpenLesson(lesson),
                leading: CircleAvatar(
                  backgroundColor: lesson.isCompleted
                      ? AppTheme.secondary.withValues(alpha: 0.14)
                      : AppTheme.primary.withValues(alpha: 0.08),
                  child: Icon(
                    locked
                        ? Icons.lock_outline_rounded
                        : lesson.isCompleted
                            ? Icons.check_rounded
                            : _iconForType(lesson.type),
                    size: 20,
                    color: locked
                        ? AppTheme.textSecondary
                        : lesson.isCompleted
                            ? AppTheme.secondary
                            : AppTheme.primary,
                  ),
                ),
                title: Text(
                  '${index + 1}. ${lesson.title}',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: locked
                        ? AppTheme.textSecondary
                        : AppTheme.textPrimary,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 3),
                  child: Row(
                    children: [
                      Text(
                        [
                          lesson.type.toUpperCase(),
                          if (lesson.formattedDuration.isNotEmpty)
                            lesson.formattedDuration,
                          if (lesson.isPreview && !course.isEnrolled) 'Preview',
                          if (lesson.isDownloaded) 'Offline ready',
                        ].join(' • '),
                        style: TextStyle(
                          fontSize: 12,
                          color: lesson.isDownloaded
                              ? AppTheme.secondary
                              : AppTheme.textSecondary,
                          fontWeight: lesson.isDownloaded
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
                trailing: (!locked && lesson.hasMedia)
                    ? (progress != null
                        ? SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              value: progress,
                              strokeWidth: 2.4,
                            ),
                          )
                        : lesson.isDownloaded
                            ? IconButton(
                                tooltip: 'Delete offline copy',
                                icon: const Icon(
                                  Icons.offline_pin_rounded,
                                  color: AppTheme.secondary,
                                ),
                                onPressed: () => onRemoveDownload(lesson.id),
                              )
                            : IconButton(
                                tooltip: 'Download for offline study',
                                icon: const Icon(
                                  Icons.download_for_offline_outlined,
                                  color: AppTheme.textSecondary,
                                ),
                                onPressed: () => onDownload(lesson),
                              ))
                    : null,
              ),
            );
          },
        );
      },
    );
  }
}

class _QuizzesTab extends ConsumerWidget {
  const _QuizzesTab({
    required this.course,
    required this.onStartQuiz,
  });

  final CourseItem course;
  final ValueChanged<QuizSummary> onStartQuiz;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!course.isEnrolled) {
      return const EmptyStateView(
        icon: Icons.lock_outline_rounded,
        title: 'Enroll to unlock quizzes',
        subtitle:
            'Practice quizzes and graded assessments become available once you enroll.',
      );
    }

    final quizzesAsync = ref.watch(courseQuizzesProvider(course.id));
    return quizzesAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) {
        final msg = err is ApiException
            ? err.userMessage
            : 'Quizzes require an internet connection to load.';
        return ErrorStateView(
          message: msg,
          onRetry: () => ref.invalidate(courseQuizzesProvider(course.id)),
        );
      },
      data: (quizzes) {
        if (quizzes.isEmpty) {
          return const EmptyStateView(
            icon: Icons.quiz_outlined,
            title: 'No quizzes yet',
            subtitle: 'Your instructor has not added quizzes to this course yet.',
          );
        }

        return ListView.separated(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
          itemCount: quizzes.length,
          separatorBuilder: (_, _) => const SizedBox(height: 10),
          itemBuilder: (_, index) {
            final quiz = quizzes[index];
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            quiz.title,
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                        ),
                        if (quiz.passed)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppTheme.success.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Passed ${quiz.bestPercent ?? 0}%',
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.success,
                              ),
                            ),
                          ),
                      ],
                    ),
                    if (quiz.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        quiz.description,
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Text(
                      [
                        '${quiz.questionCount} questions',
                        'Pass: ${quiz.passPercent}%',
                        if (quiz.timeLimitSeconds != null)
                          '${(quiz.timeLimitSeconds! / 60).ceil()} min',
                        if (quiz.maxAttempts != null)
                          'Attempts: ${quiz.attemptsUsed}/${quiz.maxAttempts}',
                      ].join(' • '),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: quiz.hasAttemptsRemaining
                            ? () => onStartQuiz(quiz)
                            : null,
                        child: Text(
                          quiz.hasAttemptsRemaining
                              ? (quiz.attemptsUsed > 0
                                  ? 'Retake / Resume quiz'
                                  : 'Start quiz')
                              : 'No attempts remaining',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _TabHeaderDelegate extends SliverPersistentHeaderDelegate {
  const _TabHeaderDelegate(this.tabBar);

  final TabBar tabBar;

  @override
  double get minExtent => tabBar.preferredSize.height;

  @override
  double get maxExtent => tabBar.preferredSize.height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      color: Colors.white,
      child: tabBar,
    );
  }

  @override
  bool shouldRebuild(covariant _TabHeaderDelegate oldDelegate) => false;
}
