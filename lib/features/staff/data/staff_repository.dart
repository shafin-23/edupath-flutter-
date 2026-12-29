import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/providers.dart';
import '../../auth/data/auth_models.dart';
import 'staff_models.dart';

final staffRepositoryProvider = Provider<StaffRepository>((ref) {
  return StaffRepository(api: ref.watch(apiClientProvider));
});

/// Repository for Instructor and Admin workflows:
/// - Analytics (`GET /dashboard`)
/// - Course authoring & lifecycle (`POST /courses`, `PUT /courses/{id}/status`)
/// - Enrolled student tracking (`GET /courses/{id}/students`)
/// - Admin user management (`GET /users`, `PATCH /users/{id}`)
class StaffRepository {
  StaffRepository({required ApiClient api}) : _api = api;

  final ApiClient _api;

  Future<DashboardData> fetchDashboard({int days = 30}) async {
    final data = await _api.get<Map<String, dynamic>>(
      '/dashboard',
      queryParameters: {'days': days},
    );
    return DashboardData.fromJson(data);
  }

  Future<List<ManagedCourseItem>> fetchManagedCourses({
    String? status,
    String? instructorId,
    String? query,
  }) async {
    final res = await _api.getWithMeta(
      '/courses',
      queryParameters: {
        'limit': 50,
        if (status != null && status.isNotEmpty) 'status': status,
        if (instructorId != null && instructorId.isNotEmpty)
          'instructorId': instructorId,
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
      },
    );

    return ((res.data as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ManagedCourseItem.fromJson)
        .toList();
  }

  Future<ManagedCourseItem> createCourse({
    required String title,
    required String category,
    String description = '',
    String level = 'beginner',
    int price = 0,
  }) async {
    final data = await _api.post<Map<String, dynamic>>(
      '/courses',
      data: {
        'title': title.trim(),
        'description': description.trim(),
        'category': category.trim(),
        'level': level,
        'price': price,
      },
    );
    return ManagedCourseItem.fromJson(data);
  }

  Future<void> updateCourseStatus(String courseId, String status) async {
    await _api.put<Map<String, dynamic>>(
      '/courses/$courseId/status',
      data: {'status': status},
    );
  }

  Future<void> addArticleLesson({
    required String courseId,
    required String title,
    required String content,
    bool isPreview = false,
  }) async {
    await _api.post<Map<String, dynamic>>(
      '/courses/$courseId/lessons',
      data: {
        'title': title.trim(),
        'type': 'article',
        'content': content.trim(),
        'isPreview': isPreview,
      },
    );
  }

  Future<List<EnrolledStudentItem>> fetchCourseStudents(String courseId) async {
    final raw = await _api.get<List<dynamic>>('/courses/$courseId/students');
    return raw
        .whereType<Map<String, dynamic>>()
        .map(EnrolledStudentItem.fromJson)
        .toList();
  }

  Future<List<UserProfile>> fetchUsers({
    String? query,
    String? role,
  }) async {
    final res = await _api.getWithMeta(
      '/users',
      queryParameters: {
        'limit': 50,
        if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        if (role != null && role.isNotEmpty) 'role': role,
      },
    );

    return ((res.data as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(UserProfile.fromJson)
        .toList();
  }

  /// Fetches admin-only user counts from `GET /users` pagination metadata
  /// (`meta.total`) so the Admin dashboard displays live instructor and total
  /// account counts without downloading full user lists.
  Future<({int totalUsers, int instructors})> fetchAdminUserCounts() async {
    final results = await Future.wait([
      _api.getWithMeta('/users', queryParameters: const {'limit': 1}),
      _api.getWithMeta(
        '/users',
        queryParameters: const {'role': 'instructor', 'limit': 1},
      ),
    ]);

    final totalUsers = (results[0].meta?['total'] as num?)?.toInt() ?? 0;
    final instructors = (results[1].meta?['total'] as num?)?.toInt() ?? 0;
    return (totalUsers: totalUsers, instructors: instructors);
  }

  Future<UserProfile> updateUser(
    String userId, {
    String? role,
    bool? isActive,
  }) async {
    final data = await _api.patch<Map<String, dynamic>>(
      '/users/$userId',
      data: {
        'role': ?role,
        'isActive': ?isActive,
      },
    );
    return UserProfile.fromJson(data);
  }
}
