import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/providers.dart';
import 'notification_models.dart';

final notificationRepositoryProvider = Provider<NotificationRepository>((ref) {
  return NotificationRepository(api: ref.watch(apiClientProvider));
});

class NotificationRepository {
  NotificationRepository({required ApiClient api}) : _api = api;

  final ApiClient _api;

  Future<List<AppNotification>> fetchNotifications() async {
    final res = await _api.getWithMeta(
      '/notifications',
      queryParameters: const {'limit': 30},
    );
    return ((res.data as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(AppNotification.fromJson)
        .toList();
  }

  Future<int> fetchUnreadCount() async {
    final data =
        await _api.get<Map<String, dynamic>>('/notifications/unread-count');
    return (data['unread'] as num?)?.toInt() ??
        (data['count'] as num?)?.toInt() ??
        0;
  }

  Future<void> markAsRead(String notificationId) async {
    await _api.post<dynamic>('/notifications/$notificationId/read');
  }

  Future<void> markAllAsRead() async {
    await _api.post<dynamic>('/notifications/read-all');
  }
}
