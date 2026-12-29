import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../notifications/presentation/notifications_button.dart';
import 'course_providers.dart';
import 'widgets/continue_learning_card.dart';
import 'widgets/course_card.dart';

/// Primary landing tab focused on getting students straight back into their
/// purchased/enrolled courses — even with unstable or zero connectivity.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  bool _downloadedOnly = false;

  Future<void> _onRefresh() async {
    await ref.read(syncControllerProvider.notifier).syncNow();
  }

  Future<void> _toggleBookmark(String courseId) async {
    await ref.read(courseRepositoryProvider).toggleBookmark(courseId);
    ref.read(syncControllerProvider.notifier).scheduleSync();
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).user;
    final continueTarget = ref.watch(continueLearningProvider);
    final coursesAsync = ref.watch(enrolledCoursesProvider(_downloadedOnly));

    final firstName = (user?.name ?? 'Student').split(' ').first;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Hi, $firstName'),
            const Text(
              'My Learning',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        actions: [
          const NotificationsBellButton(),
          IconButton(
            tooltip: 'Sync now',
            onPressed: _onRefresh,
            icon: const Icon(Icons.sync_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _onRefresh,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                children: [
                  continueTarget.when(
                    skipLoadingOnReload: true,
                    skipLoadingOnRefresh: true,
                    data: (target) {
                      if (target == null) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 20),
                        child: ContinueLearningCard(
                          target: target,
                          onResume: () => context.push(
                            '/courses/${target.courseId}/lessons/${target.lessonId}',
                          ),
                        ),
                      );
                    },
                    loading: () => const SizedBox.shrink(),
                    error: (_, _) => const SizedBox.shrink(),
                  ),
                  Row(
                    children: [
                      const Text(
                        'Your Courses',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const Spacer(),
                      FilterChip(
                        label: const Text('Offline ready'),
                        selected: _downloadedOnly,
                        onSelected: (value) =>
                            setState(() => _downloadedOnly = value),
                        visualDensity: VisualDensity.compact,
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  coursesAsync.when(
                    skipLoadingOnReload: true,
                    skipLoadingOnRefresh: true,
                    loading: () => const Padding(
                      padding: EdgeInsets.only(top: 48),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                    error: (err, _) => ErrorStateView(
                      message: err.toString(),
                      onRetry: _onRefresh,
                    ),
                    data: (courses) {
                      if (courses.isEmpty) {
                        if (_downloadedOnly) {
                          return EmptyStateView(
                            icon: Icons.download_for_offline_outlined,
                            title: 'No downloaded courses yet',
                            subtitle:
                                'Open any enrolled course and tap download on lessons you want available without internet.',
                            actionLabel: 'Show all my courses',
                            onAction: () =>
                                setState(() => _downloadedOnly = false),
                          );
                        }
                        return EmptyStateView(
                          icon: Icons.school_outlined,
                          title: 'No enrolled courses yet',
                          subtitle:
                              'Browse the catalog to enroll in a course. Once enrolled, your syllabus and progress stay accessible offline.',
                          actionLabel: 'Explore courses',
                          onAction: () => context.go('/catalog'),
                        );
                      }

                      return Column(
                        children: [
                          for (final course in courses) ...[
                            CourseCard(
                              course: course,
                              showProgress: true,
                              onTap: () =>
                                  context.push('/courses/${course.id}'),
                              onToggleBookmark: () =>
                                  _toggleBookmark(course.id),
                            ),
                            const SizedBox(height: 12),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
