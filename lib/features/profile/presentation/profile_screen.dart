import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../core/network/ws_client.dart';
import '../../../core/providers.dart';
import '../../../core/sync/sync_models.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../auth/presentation/auth_controller.dart';
import 'resilience_diagnostics_sheet.dart';

final _downloadedStorageProvider = FutureProvider<({int count, int bytes})>((ref) async {
  ref.watch(dbChangesProvider);
  final db = ref.watch(appDatabaseProvider);
  final all = await db.getAllDownloadedMedia();
  var bytes = 0;
  var count = 0;
  for (final item in all) {
    if (item.fileExists) {
      count++;
      bytes += item.sizeBytes;
    }
  }
  return (count: count, bytes: bytes);
});

final _wsStateProvider = StreamProvider<WsConnectionState>((ref) async* {
  final ws = ref.watch(wsClientProvider);
  yield ws.state;
  yield* ws.stateStream;
});

/// Profile, offline storage management, and sync health screen.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    if (mb < 1) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${mb.toStringAsFixed(1)} MB';
  }

  Future<void> _confirmLogout(BuildContext context, WidgetRef ref) async {
    final pending = ref.read(syncControllerProvider).pendingCount;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(
          pending > 0
              ? 'You have $pending unsynced offline change(s). Signing out will clear local cached data and downloaded lessons on this device.'
              : 'Signing out will clear local cached courses and downloaded lessons on this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(authControllerProvider.notifier).logout();
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(authControllerProvider).user;
    final syncState = ref.watch(syncControllerProvider);
    final isOnline = ref.watch(isOnlineProvider).value ?? true;
    final wsState =
        ref.watch(_wsStateProvider).value ?? WsConnectionState.disconnected;
    final storage = ref.watch(_downloadedStorageProvider).value;

    final lastSyncedLabel = syncState.lastSyncedAt != null
        ? DateFormat('MMM d, h:mm a').format(syncState.lastSyncedAt!.toLocal())
        : 'Not synced yet';

    return Scaffold(
      appBar: AppBar(title: const Text('Profile & Sync')),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 26,
                          backgroundColor:
                              AppTheme.primary.withValues(alpha: 0.12),
                          child: Text(
                            (user?.name.isNotEmpty == true
                                    ? user!.name[0]
                                    : 'S')
                                .toUpperCase(),
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      user?.name ?? 'User',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 17,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.textPrimary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary
                                          .withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      (user?.role ?? 'student').toUpperCase(),
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                user?.email ?? '',
                                style: const TextStyle(
                                  fontSize: 13.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Offline & Sync Health',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Column(
                    children: [
                      _StatusRow(
                        icon: isOnline
                            ? Icons.wifi_rounded
                            : Icons.wifi_off_rounded,
                        iconColor: isOnline ? AppTheme.success : AppTheme.warning,
                        label: 'Network',
                        value: isOnline ? 'Online' : 'Offline',
                      ),
                      const Divider(height: 1),
                      _StatusRow(
                        icon: Icons.bolt_rounded,
                        iconColor: wsState == WsConnectionState.connected
                            ? AppTheme.secondary
                            : AppTheme.textSecondary,
                        label: 'Live updates (WebSocket)',
                        value: switch (wsState) {
                          WsConnectionState.connected => 'Connected',
                          WsConnectionState.connecting => 'Reconnecting...',
                          WsConnectionState.disconnected => 'Idle',
                        },
                      ),
                      const Divider(height: 1),
                      InkWell(
                        onTap: () => showModalBottomSheet<void>(
                          context: context,
                          isScrollControlled: true,
                          builder: (_) => const SyncQueueSheet(),
                        ),
                        child: _StatusRow(
                          icon: Icons.cloud_upload_outlined,
                          iconColor: syncState.pendingCount > 0
                              ? AppTheme.warning
                              : AppTheme.secondary,
                          label: 'Pending offline changes',
                          value: '${syncState.pendingCount}',
                          showChevron: true,
                        ),
                      ),
                      const Divider(height: 1),
                      _StatusRow(
                        icon: Icons.history_rounded,
                        iconColor: AppTheme.primary,
                        label: 'Last synced',
                        value: lastSyncedLabel,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed:
                                    syncState.status == SyncStatus.syncing
                                        ? null
                                        : () => ref
                                            .read(
                                                syncControllerProvider.notifier)
                                            .syncNow(),
                                icon: const Icon(Icons.sync_rounded, size: 18),
                                label: Text(
                                  syncState.status == SyncStatus.syncing
                                      ? 'Syncing...'
                                      : 'Sync now',
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => showModalBottomSheet<void>(
                                  context: context,
                                  isScrollControlled: true,
                                  builder: (_) =>
                                      const ResilienceDiagnosticsSheet(),
                                ),
                                icon: const Icon(
                                  Icons.health_and_safety_outlined,
                                  size: 18,
                                ),
                                label: const Text('Diagnostics'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Offline Storage',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.download_done_rounded,
                          color: AppTheme.secondary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${storage?.count ?? 0} downloaded lesson(s)',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              Text(
                                '${_formatBytes(storage?.bytes ?? 0)} used on device',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if ((storage?.count ?? 0) > 0)
                          TextButton(
                            onPressed: () async {
                              await ref
                                  .read(downloadManagerProvider)
                                  .clearAllDownloads();
                              await ref
                                  .read(appDatabaseProvider)
                                  .clearDownloadedMediaIndex();
                            },
                            child: const Text('Clear'),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                OutlinedButton.icon(
                  onPressed: () => _confirmLogout(context, ref),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppTheme.danger,
                    side: BorderSide(
                      color: AppTheme.danger.withValues(alpha: 0.4),
                    ),
                  ),
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text('Sign out'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    this.showChevron = false,
  });

  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Icon(icon, size: 19, color: iconColor),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppTheme.textSecondary,
              ),
            ),
          ),
          Text(
            value,
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: AppTheme.textPrimary,
            ),
          ),
          if (showChevron) ...[
            const SizedBox(width: 4),
            const Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: AppTheme.textSecondary,
            ),
          ],
        ],
      ),
    );
  }
}
