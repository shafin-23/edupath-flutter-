import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../../auth/data/auth_models.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/staff_repository.dart';

/// Admin user management screen (`GET /users`, `PATCH /users/{id}`).
class AdminUsersScreen extends ConsumerStatefulWidget {
  const AdminUsersScreen({super.key});

  @override
  ConsumerState<AdminUsersScreen> createState() => _AdminUsersScreenState();
}

class _AdminUsersScreenState extends ConsumerState<AdminUsersScreen> {
  final _searchCtrl = TextEditingController();
  Timer? _debounce;

  String _query = '';
  String? _roleFilter;
  List<UserProfile> _users = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    Future.microtask(_loadUsers);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final list = await ref.read(staffRepositoryProvider).fetchUsers(
            query: _query,
            role: _roleFilter,
          );
      if (mounted) {
        setState(() {
          _users = list;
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

  Future<void> _updateUser(
    UserProfile target, {
    String? role,
    bool? isActive,
  }) async {
    try {
      await ref.read(staffRepositoryProvider).updateUser(
            target.id,
            role: role,
            isActive: isActive,
          );
      await _loadUsers();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Updated ${target.name}.')),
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
    final currentUserId = ref.watch(authControllerProvider).user?.id;

    return Scaffold(
      appBar: AppBar(title: const Text('Users & Roles')),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _searchCtrl,
              onChanged: (value) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), () {
                  if (!mounted) return;
                  setState(() => _query = value);
                  _loadUsers();
                });
              },
              decoration: const InputDecoration(
                hintText: 'Search users by name or email',
                prefixIcon: Icon(Icons.search_rounded),
              ),
            ),
          ),
          SizedBox(
            height: 44,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                for (final item in const [
                  (null, 'All'),
                  ('student', 'Students'),
                  ('instructor', 'Instructors'),
                  ('admin', 'Admins'),
                ]) ...[
                  ChoiceChip(
                    label: Text(item.$2),
                    selected: _roleFilter == item.$1,
                    onSelected: (_) {
                      setState(() => _roleFilter = item.$1);
                      _loadUsers();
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
              onRefresh: _loadUsers,
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? ErrorStateView(
                          message: _error!,
                          onRetry: _loadUsers,
                        )
                      : _users.isEmpty
                          ? const EmptyStateView(
                              icon: Icons.people_outline_rounded,
                              title: 'No matching users',
                              subtitle: 'Try a different search or role filter.',
                            )
                          : ListView.separated(
                              padding: const EdgeInsets.fromLTRB(16, 6, 16, 28),
                              itemCount: _users.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, index) {
                                final u = _users[index];
                                final isSelf = u.id == currentUserId;
                                return Card(
                                  child: ListTile(
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    title: Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            u.name,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 14.5,
                                            ),
                                          ),
                                        ),
                                        _RoleChip(role: u.role),
                                      ],
                                    ),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const SizedBox(height: 2),
                                        Text(
                                          u.email,
                                          style: const TextStyle(fontSize: 12.5),
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          u.isActive ? 'Active' : 'Disabled',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: u.isActive
                                                ? AppTheme.success
                                                : AppTheme.danger,
                                          ),
                                        ),
                                      ],
                                    ),
                                    trailing: isSelf
                                        ? const Chip(
                                            label: Text('You'),
                                            visualDensity: VisualDensity.compact,
                                          )
                                        : PopupMenuButton<String>(
                                            onSelected: (action) {
                                              if (action == 'toggle_active') {
                                                _updateUser(
                                                  u,
                                                  isActive: !u.isActive,
                                                );
                                              } else {
                                                _updateUser(u, role: action);
                                              }
                                            },
                                            itemBuilder: (_) => [
                                              const PopupMenuItem(
                                                value: 'student',
                                                child: Text('Set as Student'),
                                              ),
                                              const PopupMenuItem(
                                                value: 'instructor',
                                                child: Text('Set as Instructor'),
                                              ),
                                              const PopupMenuItem(
                                                value: 'admin',
                                                child: Text('Set as Admin'),
                                              ),
                                              const PopupMenuDivider(),
                                              PopupMenuItem(
                                                value: 'toggle_active',
                                                child: Text(
                                                  u.isActive
                                                      ? 'Disable account'
                                                      : 'Activate account',
                                                ),
                                              ),
                                            ],
                                          ),
                                  ),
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

class _RoleChip extends StatelessWidget {
  const _RoleChip({required this.role});

  final String role;

  @override
  Widget build(BuildContext context) {
    final color = switch (role) {
      'admin' => AppTheme.danger,
      'instructor' => AppTheme.primary,
      _ => AppTheme.secondary,
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        role.toUpperCase(),
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}
