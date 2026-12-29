import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../../notifications/presentation/notifications_button.dart';
import '../data/staff_models.dart';
import '../data/staff_repository.dart';

final _dashboardProvider =
    FutureProvider.family<DashboardData, int>((ref, days) {
  return ref.watch(staffRepositoryProvider).fetchDashboard(days: days);
});

final _adminUserCountsProvider =
    FutureProvider<({int totalUsers, int instructors})>((ref) {
  return ref.watch(staffRepositoryProvider).fetchAdminUserCounts();
});

/// Role-specific analytics dashboard for Instructors (their courses) and
/// Admins (platform-wide overview).
class StaffDashboardScreen extends ConsumerStatefulWidget {
  const StaffDashboardScreen({super.key});

  @override
  ConsumerState<StaffDashboardScreen> createState() =>
      _StaffDashboardScreenState();
}

class _StaffDashboardScreenState extends ConsumerState<StaffDashboardScreen> {
  int _days = 30;

  Future<void> _refresh() async {
    final isAdmin = ref.read(authControllerProvider).user?.isAdmin == true;
    ref.invalidate(_dashboardProvider(_days));
    if (isAdmin) {
      ref.invalidate(_adminUserCountsProvider);
    }
    await ref.read(_dashboardProvider(_days).future);
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(authControllerProvider).user;
    final isAdmin = user?.isAdmin == true;
    final dashboardAsync = ref.watch(_dashboardProvider(_days));
    final adminCounts =
        isAdmin ? ref.watch(_adminUserCountsProvider).value : null;

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(isAdmin ? 'Admin Overview' : 'Instructor Dashboard'),
            Text(
              isAdmin
                  ? 'Platform-wide activity & health'
                  : 'Your courses & student progress',
              style: const TextStyle(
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
            tooltip: 'Refresh analytics',
            onPressed: _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              child: dashboardAsync.when(
                skipLoadingOnReload: true,
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => ErrorStateView(
                  message: err is ApiException ? err.userMessage : err.toString(),
                  onRetry: _refresh,
                ),
                data: (data) => ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    Row(
                      children: [
                        const Text(
                          'Time range',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                        const Spacer(),
                        for (final d in const [7, 30, 90]) ...[
                          ChoiceChip(
                            label: Text('${d}d'),
                            selected: _days == d,
                            onSelected: (_) => setState(() => _days = d),
                            visualDensity: VisualDensity.compact,
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                    const SizedBox(height: 14),
                    _MetricsGrid(
                      totals: data.totals,
                      isAdmin: isAdmin,
                      instructorCount: adminCounts?.instructors,
                      totalUserCount: adminCounts?.totalUsers,
                    ),
                    const SizedBox(height: 18),
                    _DailyTrendCard(daily: data.daily),
                    const SizedBox(height: 18),
                    const Text(
                      'Top Courses',
                      style: TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (data.topCourses.isEmpty)
                      const Card(
                        child: Padding(
                          padding: EdgeInsets.all(16),
                          child: Text(
                            'No course activity recorded in this window yet.',
                            style: TextStyle(color: AppTheme.textSecondary),
                          ),
                        ),
                      )
                    else
                      for (final course in data.topCourses) ...[
                        Card(
                          child: ListTile(
                            onTap: () => context.push('/courses/${course.id}'),
                            title: Text(
                              course.title,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 14.5,
                              ),
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                '${course.students} students • ${course.completionPercent}% avg completion'
                                '${course.ratingAverage != null ? ' • ★ ${course.ratingAverage!.toStringAsFixed(1)}' : ''}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ),
                            trailing: Text(
                              'BDT ${course.revenue}',
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primary,
                                fontSize: 13.5,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MetricsGrid extends StatelessWidget {
  const _MetricsGrid({
    required this.totals,
    required this.isAdmin,
    this.instructorCount,
    this.totalUserCount,
  });

  final DashboardTotals totals;
  final bool isAdmin;
  final int? instructorCount;
  final int? totalUserCount;

  @override
  Widget build(BuildContext context) {
    final items = [
      (
        'Courses',
        '${totals.publishedCourses}/${totals.courses}',
        'Published / Total',
        Icons.menu_book_rounded,
        AppTheme.primary,
      ),
      (
        'Students',
        '${totals.students}',
        '${totals.enrollments} enrollments',
        Icons.groups_rounded,
        AppTheme.secondary,
      ),
      if (isAdmin) ...[
        (
          'Instructors',
          instructorCount != null ? '$instructorCount' : '—',
          'Course faculty',
          Icons.cast_for_education_rounded,
          AppTheme.primary,
        ),
        (
          'Total Users',
          totalUserCount != null ? '$totalUserCount' : '—',
          'All registered accounts',
          Icons.manage_accounts_rounded,
          AppTheme.secondary,
        ),
      ],
      (
        'Completion',
        '${totals.completionPercent}%',
        'Average progress',
        Icons.trending_up_rounded,
        AppTheme.success,
      ),
      (
        'Revenue',
        'BDT ${totals.revenue}',
        'Paid orders',
        Icons.payments_outlined,
        AppTheme.primary,
      ),
      (
        'Avg Rating',
        totals.averageRating != null
            ? totals.averageRating!.toStringAsFixed(1)
            : '—',
        'Student feedback',
        Icons.star_rounded,
        AppTheme.warning,
      ),
      (
        'To Grade',
        '${totals.submissionsToGrade}',
        'Pending assignments',
        Icons.assignment_late_outlined,
        totals.submissionsToGrade > 0 ? AppTheme.danger : AppTheme.textSecondary,
      ),
    ];

    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.45,
      ),
      itemBuilder: (_, index) {
        final item = items[index];
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(
                  children: [
                    Icon(item.$4, size: 18, color: item.$5),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        item.$1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  item.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.textPrimary,
                  ),
                ),
                Text(
                  item.$3,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DailyTrendCard extends StatelessWidget {
  const _DailyTrendCard({required this.daily});

  final List<DailyMetric> daily;

  @override
  Widget build(BuildContext context) {
    final visible =
        daily.length > 14 ? daily.sublist(daily.length - 14) : daily;
    final maxEnroll = visible.fold<int>(
      1,
      (prev, e) => max(prev, e.enrollments),
    );

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Daily Enrollments (Recent)',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 14),
            if (visible.isEmpty)
              const Text(
                'No daily enrollment records yet.',
                style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
              )
            else
              SizedBox(
                height: 110,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (final day in visible)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Tooltip(
                            message:
                                '${day.date}: ${day.enrollments} enrollments (BDT ${day.revenue})',
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Flexible(
                                  child: FractionallySizedBox(
                                    heightFactor: max(
                                      0.08,
                                      day.enrollments / maxEnroll,
                                    ),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        color: day.enrollments > 0
                                            ? AppTheme.secondary
                                            : AppTheme.border,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  day.date.length >= 10
                                      ? day.date.substring(8, 10)
                                      : day.date,
                                  style: const TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
