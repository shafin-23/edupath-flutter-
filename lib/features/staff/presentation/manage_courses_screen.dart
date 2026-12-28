import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/staff_models.dart';
import '../data/staff_repository.dart';

/// Course management workspace for Instructors (own courses) and Admins (all courses).
class ManageCoursesScreen extends ConsumerStatefulWidget {
  const ManageCoursesScreen({super.key});

  @override
  ConsumerState<ManageCoursesScreen> createState() =>
      _ManageCoursesScreenState();
}

class _ManageCoursesScreenState extends ConsumerState<ManageCoursesScreen> {
  String? _statusFilter;
  List<ManagedCourseItem> _courses = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadCourses);
  }

  Future<void> _loadCourses() async {
    final user = ref.read(authControllerProvider).user;
    if (user == null) return;

    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final list = await ref.read(staffRepositoryProvider).fetchManagedCourses(
            status: _statusFilter,
            instructorId: user.isInstructor ? user.id : null,
          );
      if (mounted) {
        setState(() {
          _courses = list;
          _loading = false;
        });
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _error = e.userMessage;
          _loading = false;
        });
      }
    }
  }

  Future<void> _changeStatus(ManagedCourseItem course, String nextStatus) async {
    try {
      await ref
          .read(staffRepositoryProvider)
          .updateCourseStatus(course.id, nextStatus);
      await _loadCourses();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('"${course.title}" marked as $nextStatus.'),
        ),
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.userMessage)),
      );
    }
  }

  Future<void> _openCreateCourseDialog() async {
    final titleCtrl = TextEditingController();
    final categoryCtrl = TextEditingController(text: 'General');
    final descCtrl = TextEditingController();
    final priceCtrl = TextEditingController(text: '0');
    var level = 'beginner';

    final created = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: EdgeInsets.fromLTRB(
            20,
            18,
            20,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Create Course (Draft)',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(labelText: 'Course title'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: categoryCtrl,
                  decoration: const InputDecoration(labelText: 'Category'),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        initialValue: level,
                        decoration: const InputDecoration(labelText: 'Level'),
                        items: const [
                          DropdownMenuItem(
                            value: 'beginner',
                            child: Text('Beginner'),
                          ),
                          DropdownMenuItem(
                            value: 'intermediate',
                            child: Text('Intermediate'),
                          ),
                          DropdownMenuItem(
                            value: 'advanced',
                            child: Text('Advanced'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v != null) setSheetState(() => level = v);
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: TextInputType.number,
                        decoration:
                            const InputDecoration(labelText: 'Price (BDT)'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () async {
                    if (titleCtrl.text.trim().isEmpty ||
                        categoryCtrl.text.trim().isEmpty) {
                      return;
                    }
                    try {
                      await ref.read(staffRepositoryProvider).createCourse(
                            title: titleCtrl.text,
                            category: categoryCtrl.text,
                            description: descCtrl.text,
                            level: level,
                            price: int.tryParse(priceCtrl.text.trim()) ?? 0,
                          );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } on ApiException catch (e) {
                      if (!ctx.mounted) return;
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(content: Text(e.userMessage)),
                      );
                    }
                  },
                  child: const Text('Create draft course'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    titleCtrl.dispose();
    categoryCtrl.dispose();
    descCtrl.dispose();
    priceCtrl.dispose();

    if (created == true) {
      await _loadCourses();
    }
  }

  Future<void> _openAddLessonDialog(ManagedCourseItem course) async {
    final titleCtrl = TextEditingController();
    final contentCtrl = TextEditingController();

    final added = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(
          20,
          18,
          20,
          MediaQuery.of(ctx).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Add Lesson to "${course.title}"',
              style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: 'Lesson title'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: contentCtrl,
              maxLines: 4,
              decoration:
                  const InputDecoration(labelText: 'Reading / Lesson content'),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                try {
                  await ref.read(staffRepositoryProvider).addArticleLesson(
                        courseId: course.id,
                        title: titleCtrl.text,
                        content: contentCtrl.text,
                      );
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } on ApiException catch (e) {
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(ctx).showSnackBar(
                    SnackBar(content: Text(e.userMessage)),
                  );
                }
              },
              child: const Text('Save lesson'),
            ),
          ],
        ),
      ),
    );

    titleCtrl.dispose();
    contentCtrl.dispose();

    if (added == true) {
      await _loadCourses();
    }
  }

  Future<void> _showCourseStudents(ManagedCourseItem course) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EnrolledStudentsSheet(course: course),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = ref.watch(authControllerProvider).user?.isAdmin == true;

    return Scaffold(
      appBar: AppBar(
        title: Text(isAdmin ? 'All Courses' : 'My Taught Courses'),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _openCreateCourseDialog,
        icon: const Icon(Icons.add_rounded),
        label: const Text('New course'),
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              children: [
                for (final item in const [
                  (null, 'All'),
                  ('published', 'Published'),
                  ('draft', 'Draft'),
                  ('archived', 'Archived'),
                ]) ...[
                  ChoiceChip(
                    label: Text(item.$2),
                    selected: _statusFilter == item.$1,
                    onSelected: (_) {
                      setState(() => _statusFilter = item.$1);
                      _loadCourses();
                    },
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _loadCourses,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? ErrorStateView(
                          message: _error!,
                          onRetry: _loadCourses,
                        )
                      : _courses.isEmpty
                          ? EmptyStateView(
                              icon: Icons.school_outlined,
                              title: 'No courses found',
                              subtitle:
                                  'Create a new draft course or switch the status filter.',
                              actionLabel: 'Create course',
                              onAction: _openCreateCourseDialog,
                            )
                          : ListView.separated(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 8, 16, 88),
                              itemCount: _courses.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (_, index) {
                                final c = _courses[index];
                                return _ManagedCourseCard(
                                  course: c,
                                  showInstructor: isAdmin,
                                  onOpen: () => context.push('/courses/${c.id}'),
                                  onStudents: () => _showCourseStudents(c),
                                  onAddLesson: () => _openAddLessonDialog(c),
                                  onStatusSelected: (s) => _changeStatus(c, s),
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

class _ManagedCourseCard extends StatelessWidget {
  const _ManagedCourseCard({
    required this.course,
    required this.showInstructor,
    required this.onOpen,
    required this.onStudents,
    required this.onAddLesson,
    required this.onStatusSelected,
  });

  final ManagedCourseItem course;
  final bool showInstructor;
  final VoidCallback onOpen;
  final VoidCallback onStudents;
  final VoidCallback onAddLesson;
  final ValueChanged<String> onStatusSelected;

  @override
  Widget build(BuildContext context) {
    final (Color badgeColor, String badgeText) = switch (course.status) {
      'published' => (AppTheme.success, 'PUBLISHED'),
      'archived' => (AppTheme.textSecondary, 'ARCHIVED'),
      _ => (AppTheme.warning, 'DRAFT'),
    };

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    badgeText,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: badgeColor,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  course.category,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const Spacer(),
                PopupMenuButton<String>(
                  tooltip: 'Change status',
                  onSelected: onStatusSelected,
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'published',
                      child: Text('Publish course'),
                    ),
                    PopupMenuItem(
                      value: 'draft',
                      child: Text('Move to draft'),
                    ),
                    PopupMenuItem(
                      value: 'archived',
                      child: Text('Archive course'),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              course.title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            if (showInstructor && course.instructorName.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                'Instructor: ${course.instructorName}',
                style: const TextStyle(
                  fontSize: 12.5,
                  color: AppTheme.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Text(
              '${course.lessonCount} lessons • ${course.studentCount} students • ${course.price > 0 ? 'BDT ${course.price}' : 'Free'}',
              style: const TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: onStudents,
                  icon: const Icon(Icons.groups_outlined, size: 17),
                  label: const Text('Students'),
                ),
                OutlinedButton.icon(
                  onPressed: onAddLesson,
                  icon: const Icon(Icons.post_add_rounded, size: 17),
                  label: const Text('Add lesson'),
                ),
                TextButton(
                  onPressed: onOpen,
                  child: const Text('Preview'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _EnrolledStudentsSheet extends ConsumerWidget {
  const _EnrolledStudentsSheet({required this.course});

  final ManagedCourseItem course;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      maxChildSize: 0.9,
      builder: (_, scrollController) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Enrolled Students • ${course.title}',
              style: const TextStyle(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: FutureBuilder<List<EnrolledStudentItem>>(
                future: ref
                    .read(staffRepositoryProvider)
                    .fetchCourseStudents(course.id),
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    final err = snapshot.error;
                    return ErrorStateView(
                      message:
                          err is ApiException ? err.userMessage : err.toString(),
                    );
                  }
                  final students = snapshot.data ?? const [];
                  if (students.isEmpty) {
                    return const EmptyStateView(
                      icon: Icons.person_outline_rounded,
                      title: 'No students enrolled yet',
                      subtitle:
                          'Enrolled learners and their completion percentages will appear here.',
                    );
                  }

                  return ListView.separated(
                    controller: scrollController,
                    itemCount: students.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final s = students[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          s.name,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          s.email,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTheme.secondary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${s.percent}%',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              color: AppTheme.secondary,
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
