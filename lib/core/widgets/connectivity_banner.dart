import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';
import '../sync/sync_models.dart';
import '../theme/app_theme.dart';

/// Compact, non-blocking banner showing connectivity and offline sync state.
///
/// Stays hidden when the student is online and fully synced so it never
/// distracts from studying.
class ConnectivityBanner extends ConsumerWidget {
  const ConnectivityBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isOnline = ref.watch(isOnlineProvider).value ?? true;
    final syncState = ref.watch(syncControllerProvider);

    if (isOnline &&
        syncState.status == SyncStatus.idle &&
        syncState.pendingCount == 0 &&
        syncState.lastError == null) {
      return const SizedBox.shrink();
    }

    final Color bgColor;
    final Color fgColor;
    final IconData icon;
    final String text;
    final bool showSyncAction;

    if (!isOnline) {
      bgColor = const Color(0xFFFEF3C7);
      fgColor = const Color(0xFF92400E);
      icon = Icons.wifi_off_rounded;
      text = syncState.pendingCount > 0
          ? 'Offline • ${syncState.pendingCount} study change(s) saved locally'
          : 'Offline mode • Showing cached & downloaded courses';
      showSyncAction = false;
    } else if (syncState.status == SyncStatus.syncing) {
      bgColor = const Color(0xFFE0F2FE);
      fgColor = const Color(0xFF075985);
      icon = Icons.sync_rounded;
      text = 'Syncing your progress...';
      showSyncAction = false;
    } else if (syncState.lastError != null) {
      bgColor = const Color(0xFFFEE2E2);
      fgColor = AppTheme.danger;
      icon = Icons.cloud_off_rounded;
      text = 'Sync paused • Local progress is safe';
      showSyncAction = true;
    } else {
      bgColor = const Color(0xFFECFDF5);
      fgColor = AppTheme.secondary;
      icon = Icons.cloud_upload_outlined;
      text = '${syncState.pendingCount} change(s) ready to sync';
      showSyncAction = true;
    }

    return Material(
      color: bgColor,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 17, color: fgColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: TextStyle(
                  color: fgColor,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (showSyncAction)
              TextButton(
                onPressed: () =>
                    ref.read(syncControllerProvider.notifier).syncNow(),
                style: TextButton.styleFrom(
                  foregroundColor: fgColor,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  minimumSize: const Size(0, 28),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('Sync now'),
              ),
          ],
        ),
      ),
    );
  }
}
