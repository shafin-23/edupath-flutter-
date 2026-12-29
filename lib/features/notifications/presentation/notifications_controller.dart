import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_error.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/providers.dart';
import '../../auth/presentation/auth_controller.dart';
import '../data/notification_models.dart';
import '../data/notification_repository.dart';

class NotificationsState {
  const NotificationsState({
    this.items = const [],
    this.unreadCount = 0,
    this.loading = false,
    this.error,
  });

  final List<AppNotification> items;
  final int unreadCount;
  final bool loading;
  final String? error;

  NotificationsState copyWith({
    List<AppNotification>? items,
    int? unreadCount,
    bool? loading,
    String? error,
    bool clearError = false,
  }) {
    return NotificationsState(
      items: items ?? this.items,
      unreadCount: unreadCount ?? this.unreadCount,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Manages notification badge counts and inbox state, updating live whenever
/// the WebSocket delivers a `notification.created` event.
class NotificationsController extends Notifier<NotificationsState> {
  StreamSubscription<WsEvent>? _wsSub;

  @override
  NotificationsState build() {
    final auth = ref.watch(authControllerProvider);
    if (!auth.isAuthenticated) {
      return const NotificationsState();
    }

    final ws = ref.watch(wsClientProvider);
    _wsSub = ws.events.listen((event) {
      if (event.type == 'notification.created') {
        _handleIncomingNotification(event.data);
      }
    });

    ref.onDispose(() {
      _wsSub?.cancel();
    });

    Future.microtask(refreshUnreadCount);
    return const NotificationsState();
  }

  void _handleIncomingNotification(Map<String, dynamic> payload) {
    try {
      final incoming = AppNotification.fromJson(payload);
      final alreadyExists = state.items.any((n) => n.id == incoming.id);
      if (alreadyExists) return;

      state = state.copyWith(
        items: [incoming, ...state.items],
        unreadCount: state.unreadCount + (incoming.isUnread ? 1 : 0),
      );
    } catch (_) {
      // Fall back to a lightweight count refresh if the frame payload differs.
      refreshUnreadCount();
    }
  }

  Future<void> refreshUnreadCount() async {
    try {
      final count =
          await ref.read(notificationRepositoryProvider).fetchUnreadCount();
      state = state.copyWith(unreadCount: count);
    } catch (_) {
      // Offline or transient errors keep the existing badge untouched.
    }
  }

  Future<void> loadInbox() async {
    state = state.copyWith(loading: true, clearError: true);
    try {
      final list =
          await ref.read(notificationRepositoryProvider).fetchNotifications();
      final unread = list.where((n) => n.isUnread).length;
      state = state.copyWith(
        items: list,
        unreadCount: unread,
        loading: false,
      );
    } on ApiException catch (e) {
      state = state.copyWith(loading: false, error: e.userMessage);
    } catch (_) {
      state = state.copyWith(
        loading: false,
        error: 'Unable to load notifications right now.',
      );
    }
  }

  Future<void> markRead(AppNotification item) async {
    if (!item.isUnread) return;

    // Optimistic UI update so tapping feels immediate.
    final updated = [
      for (final n in state.items)
        if (n.id == item.id) n.markReadNow() else n,
    ];
    state = state.copyWith(
      items: updated,
      unreadCount: (state.unreadCount - 1).clamp(0, 9999),
    );

    try {
      await ref.read(notificationRepositoryProvider).markAsRead(item.id);
    } catch (_) {
      await loadInbox();
    }
  }

  Future<void> markAllRead() async {
    if (state.unreadCount == 0) return;

    final updated = [
      for (final n in state.items) n.isUnread ? n.markReadNow() : n,
    ];
    state = state.copyWith(items: updated, unreadCount: 0);

    try {
      await ref.read(notificationRepositoryProvider).markAllAsRead();
    } catch (_) {
      await loadInbox();
    }
  }
}

final notificationsControllerProvider =
    NotifierProvider<NotificationsController, NotificationsState>(
  NotificationsController.new,
);
