import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import 'course_providers.dart';
import 'widgets/course_card.dart';

class CatalogScreen extends ConsumerStatefulWidget {
  const CatalogScreen({super.key});

  @override
  ConsumerState<CatalogScreen> createState() => _CatalogScreenState();
}

class _CatalogScreenState extends ConsumerState<CatalogScreen> {
  final _searchController = TextEditingController();
  Timer? _debounce;

  String _query = '';
  String? _selectedLevel;
  bool _bookmarkedOnly = false;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_refreshFromServer);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshFromServer() async {
    final online = await ref.read(connectivityServiceProvider).checkOnline();
    if (!online) return;

    if (mounted) setState(() => _refreshing = true);
    try {
      await ref.read(courseRepositoryProvider).refreshCatalogFromServer(
            query: _query,
            level: _selectedLevel,
          );
    } catch (_) {
      // Cached courses remain visible even if refresh fails on slow networks.
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  void _onSearchChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      setState(() => _query = value);
      _refreshFromServer();
    });
  }

  Future<void> _toggleBookmark(String courseId) async {
    await ref.read(courseRepositoryProvider).toggleBookmark(courseId);
    ref.read(syncControllerProvider.notifier).scheduleSync();
  }

  @override
  Widget build(BuildContext context) {
    final filter = CatalogFilter(
      query: _query,
      level: _selectedLevel,
      bookmarkedOnly: _bookmarkedOnly,
    );
    final coursesAsync = ref.watch(catalogCoursesProvider(filter));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Explore Courses'),
        actions: [
          if (_refreshing)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchController,
              onChanged: _onSearchChanged,
              decoration: InputDecoration(
                hintText: 'Search courses, topics, or instructors',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: _query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _query = '');
                        },
                      )
                    : null,
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                FilterChip(
                  label: const Text('Saved'),
                  avatar: const Icon(Icons.bookmark_rounded, size: 16),
                  selected: _bookmarkedOnly,
                  onSelected: (v) => setState(() => _bookmarkedOnly = v),
                ),
                const SizedBox(width: 8),
                for (final level in const [
                  (null, 'All levels'),
                  ('beginner', 'Beginner'),
                  ('intermediate', 'Intermediate'),
                  ('advanced', 'Advanced'),
                ]) ...[
                  ChoiceChip(
                    label: Text(level.$2),
                    selected: _selectedLevel == level.$1,
                    onSelected: (_) {
                      setState(() => _selectedLevel = level.$1);
                      _refreshFromServer();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {
                await ref.read(syncControllerProvider.notifier).syncNow();
                await _refreshFromServer();
              },
              child: coursesAsync.when(
                skipLoadingOnReload: true,
                skipLoadingOnRefresh: true,
                loading: () =>
                    const Center(child: CircularProgressIndicator()),
                error: (err, _) => ErrorStateView(
                  message: err.toString(),
                  onRetry: _refreshFromServer,
                ),
                data: (courses) {
                  if (courses.isEmpty) {
                    return EmptyStateView(
                      icon: _bookmarkedOnly
                          ? Icons.bookmark_border_rounded
                          : Icons.search_off_rounded,
                      title: _bookmarkedOnly
                          ? 'No saved courses yet'
                          : 'No matching courses found',
                      subtitle: _bookmarkedOnly
                          ? 'Tap the bookmark icon on any course to save it for later — even offline.'
                          : 'Try a different keyword or clear your filters.',
                      actionLabel:
                          (_query.isNotEmpty || _selectedLevel != null || _bookmarkedOnly)
                              ? 'Clear filters'
                              : null,
                      onAction: () {
                        _searchController.clear();
                        setState(() {
                          _query = '';
                          _selectedLevel = null;
                          _bookmarkedOnly = false;
                        });
                      },
                    );
                  }

                  return ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
                    itemCount: courses.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, index) {
                      final course = courses[index];
                      return CourseCard(
                        course: course,
                        onTap: () => context.push('/courses/${course.id}'),
                        onToggleBookmark: () => _toggleBookmark(course.id),
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
