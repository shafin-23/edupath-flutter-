import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/state_views.dart';
import 'notifications_controller.dart';

/// AppBar bell icon with live WebSocket-driven unread badge and inbox sheet.
class NotificationsBellButton extends ConsumerWidget {
  const NotificationsBellButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(
      notificationsControllerProvider.select((s) => s.unreadCount),
    );

    return IconButton(
      tooltip: 'Notifications',
      onPressed: () {
        ref.read(notificationsControllerProvider.notifier).loadInbox();
        showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          builder: (_) => const _NotificationsInboxSheet(),
        );
      },
      icon: Badge(
        isLabelVisible: unread > 0,
        label: Text(unread > 99 ? '99+' : '$unread'),
        child: const Icon(Icons.notifications_none_rounded),
      ),
    );
  }
}

class _NotificationsInboxSheet extends ConsumerWidget {
  const _NotificationsInboxSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(notificationsControllerProvider);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.65,
      maxChildSize: 0.9,
      builder: (_, scrollController) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          children: [
            Row(
              children: [
                const Text(
                  'Notifications',
                  style: TextStyle(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                if (state.unreadCount > 0)
                  TextButton(
                    onPressed: () => ref
                        .read(notificationsControllerProvider.notifier)
                        .markAllRead(),
                    child: const Text('Mark all read'),
                  ),
              ],
            ),
            const Divider(height: 16),
            Expanded(
              child: state.loading && state.items.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : state.error != null && state.items.isEmpty
                      ? ErrorStateView(
                          message: state.error!,
                          onRetry: () => ref
                              .read(notificationsControllerProvider.notifier)
                              .loadInbox(),
                        )
                      : state.items.isEmpty
                          ? const EmptyStateView(
                              icon: Icons.notifications_off_outlined,
                              title: 'All caught up',
                              subtitle:
                                  'Course updates, order confirmations, and study reminders will appear here in real time.',
                            )
                          : ListView.separated(
                              controller: scrollController,
                              itemCount: state.items.length,
                              separatorBuilder: (_, _) =>
                                  const Divider(height: 1),
                              itemBuilder: (_, index) {
                                final item = state.items[index];
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  onTap: () => ref
                                      .read(notificationsControllerProvider
                                          .notifier)
                                      .markRead(item),
                                  leading: CircleAvatar(
                                    radius: 18,
                                    backgroundColor: item.isUnread
                                        ? AppTheme.primary
                                            .withValues(alpha: 0.12)
                                        : AppTheme.surfaceBg,
                                    child: Icon(
                                      item.isUnread
                                          ? Icons.notifications_active_outlined
                                          : Icons.notifications_none_rounded,
                                      size: 18,
                                      color: item.isUnread
                                          ? AppTheme.primary
                                          : AppTheme.textSecondary,
                                    ),
                                  ),
                                  title: Text(
                                    item.title,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: item.isUnread
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                      color: AppTheme.textPrimary,
                                    ),
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      if (item.body.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          item.body,
                                          style: const TextStyle(
                                            fontSize: 13,
                                            color: AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 4),
                                      Text(
                                        DateFormat('MMM d, h:mm a').format(
                                          item.createdAt.toLocal(),
                                        ),
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: AppTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                  trailing: item.isUnread
                                      ? Container(
                                          width: 8,
                                          height: 8,
                                          decoration: const BoxDecoration(
                                            color: AppTheme.secondary,
                                            shape: BoxShape.circle,
                                          ),
                                        )
                                      : null,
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
