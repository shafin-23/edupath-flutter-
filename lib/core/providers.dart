import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'media/download_manager.dart';
import 'network/api_client.dart';
import 'network/api_error.dart';
import 'network/connectivity_service.dart';
import 'network/ws_client.dart';
import 'storage/app_database.dart';
import 'storage/token_storage.dart';
import 'sync/sync_engine.dart';
import 'sync/sync_models.dart';

/// Must be overridden in `ProviderScope` at startup after opening SQLite.
final appDatabaseProvider = Provider<AppDatabase>((ref) {
  throw UnimplementedError('appDatabaseProvider must be overridden in main()');
});

final tokenStorageProvider = Provider<TokenStorage>((ref) {
  return SecureTokenStorage();
});

final connectivityServiceProvider = Provider<ConnectivityService>((ref) {
  return ConnectivityService();
});

/// Broadcast stream notifying UI providers whenever SQLite tables update.
final dbChangesProvider = StreamProvider<int>((ref) {
  final db = ref.watch(appDatabaseProvider);
  var tick = 0;
  return db.changes.map((_) => ++tick);
});

/// Live online/offline boolean stream initialized with the current status.
final isOnlineProvider = StreamProvider<bool>((ref) async* {
  final service = ref.watch(connectivityServiceProvider);
  yield await service.checkOnline();
  yield* service.onStatusChanged;
});

/// Lightweight event bus for forced session-expiry events (e.g. revoked
/// token or WS 4403), listened to by AuthController to wipe local state.
class SessionExpiryBus {
  final _controller = StreamController<void>.broadcast();

  Stream<void> get stream => _controller.stream;

  void notifyExpired() {
    if (!_controller.isClosed) {
      _controller.add(null);
    }
  }

  Future<void> dispose() => _controller.close();
}

final Provider<SessionExpiryBus> sessionExpiredEventsProvider =
    Provider<SessionExpiryBus>((ref) {
  final bus = SessionExpiryBus();
  ref.onDispose(bus.dispose);
  return bus;
});

final Provider<ApiClient> apiClientProvider = Provider<ApiClient>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);
  final sessionExpired = ref.watch(sessionExpiredEventsProvider);

  return ApiClient(
    tokenStorage: tokenStorage,
    onTokenRefreshed: (session) async {
      // Keep the active WebSocket authenticated after silent JWT rotation.
      ref.read(wsClientProvider).updateToken(session.accessToken);
    },
    onSessionExpired: () async {
      sessionExpired.notifyExpired();
    },
  );
});

final Provider<WsClient> wsClientProvider = Provider<WsClient>((ref) {
  final tokenStorage = ref.watch(tokenStorageProvider);
  final sessionExpired = ref.watch(sessionExpiredEventsProvider);

  final client = WsClient(
    getAccessToken: () async => (await tokenStorage.readSession())?.accessToken,
    refreshAccessToken: () async {
      final refreshed = await ref.read(apiClientProvider).refreshSessionNow();
      return refreshed?.accessToken;
    },
    onSessionRevoked: () async {
      sessionExpired.notifyExpired();
    },
  );

  ref.onDispose(client.dispose);
  return client;
});

final syncEngineProvider = Provider<SyncEngine>((ref) {
  return SyncEngine(
    db: ref.watch(appDatabaseProvider),
    api: ref.watch(apiClientProvider),
    connectivity: ref.watch(connectivityServiceProvider),
  );
});

final downloadManagerProvider = Provider<DownloadManager>((ref) {
  final manager = DownloadManager(
    api: ref.watch(apiClientProvider),
    db: ref.watch(appDatabaseProvider),
  );
  ref.onDispose(() {
    manager.dispose();
  });
  return manager;
});

final downloadProgressProvider = StreamProvider<Map<String, double>>((ref) {
  return ref.watch(downloadManagerProvider).progressStream;
});

/// Manages background and user-triggered sync runs, reacting automatically to:
/// - connectivity restoration
/// - WebSocket `sync.changed` and `order.updated` events
/// - local outbox mutations
class SyncController extends Notifier<SyncState> {
  StreamSubscription<bool>? _connectivitySub;
  StreamSubscription<WsEvent>? _wsSub;
  StreamSubscription<void>? _dbSub;
  Timer? _debounce;

  @override
  SyncState build() {
    final connectivity = ref.watch(connectivityServiceProvider);
    final ws = ref.watch(wsClientProvider);
    final db = ref.watch(appDatabaseProvider);

    _connectivitySub = connectivity.onStatusChanged.listen((online) {
      if (!online) {
        state = state.copyWith(status: SyncStatus.offline);
      } else {
        if (state.status == SyncStatus.offline) {
          state = state.copyWith(status: SyncStatus.idle);
        }
        syncNow();
      }
    });

    _wsSub = ws.events.listen((event) {
      if (event.type == 'sync.changed' || event.type == 'order.updated') {
        syncNow();
      }
    });

    _dbSub = db.changes.listen((_) {
      _refreshPendingCount();
    });

    ref.onDispose(() {
      _debounce?.cancel();
      _connectivitySub?.cancel();
      _wsSub?.cancel();
      _dbSub?.cancel();
    });

    Future.microtask(_loadInitialMeta);
    return const SyncState();
  }

  Future<void> _loadInitialMeta() async {
    final db = ref.read(appDatabaseProvider);
    final pending = await db.getPendingMutationCount();
    final lastSyncedRaw = await db.getSyncMeta('last_synced_at');
    final online = await ref.read(connectivityServiceProvider).checkOnline();

    state = state.copyWith(
      pendingCount: pending,
      lastSyncedAt:
          lastSyncedRaw != null ? DateTime.tryParse(lastSyncedRaw) : null,
      status: online ? SyncStatus.idle : SyncStatus.offline,
    );
  }

  Future<void> _refreshPendingCount() async {
    final pending =
        await ref.read(appDatabaseProvider).getPendingMutationCount();
    if (pending != state.pendingCount) {
      state = state.copyWith(pendingCount: pending);
    }
  }

  /// Debounced sync triggered right after local writes (e.g. bookmark toggle,
  /// progress save, note edit) so rapid taps batch into a single push.
  void scheduleSync({Duration delay = const Duration(milliseconds: 900)}) {
    _debounce?.cancel();
    _debounce = Timer(delay, () {
      syncNow();
    });
  }

  Future<void> syncNow() async {
    final session = await ref.read(tokenStorageProvider).readSession();
    if (session == null) return;

    final online = await ref.read(connectivityServiceProvider).checkOnline();
    if (!online) {
      final pending =
          await ref.read(appDatabaseProvider).getPendingMutationCount();
      state = state.copyWith(
        status: SyncStatus.offline,
        pendingCount: pending,
      );
      return;
    }

    state = state.copyWith(
      status: SyncStatus.syncing,
      clearError: true,
      clearRejected: true,
    );

    try {
      final result = await ref.read(syncEngineProvider).syncAll();
      final pending =
          await ref.read(appDatabaseProvider).getPendingMutationCount();
      final lastSyncedRaw =
          await ref.read(appDatabaseProvider).getSyncMeta('last_synced_at');

      state = state.copyWith(
        status: SyncStatus.idle,
        pendingCount: pending,
        lastSyncedAt: lastSyncedRaw != null
            ? DateTime.tryParse(lastSyncedRaw)
            : DateTime.now().toUtc(),
        lastRejectedMessage: result.rejectedMessages.isNotEmpty
            ? result.rejectedMessages.first
            : null,
      );
    } on ApiException catch (e) {
      final pending =
          await ref.read(appDatabaseProvider).getPendingMutationCount();
      state = state.copyWith(
        status: e.isNetworkError ? SyncStatus.offline : SyncStatus.error,
        pendingCount: pending,
        lastError: e.isNetworkError ? null : e.userMessage,
      );
    } catch (_) {
      final pending =
          await ref.read(appDatabaseProvider).getPendingMutationCount();
      state = state.copyWith(
        status: SyncStatus.error,
        pendingCount: pending,
        lastError: 'Sync paused temporarily. Will retry automatically.',
      );
    }
  }
}

final syncControllerProvider =
    NotifierProvider<SyncController, SyncState>(SyncController.new);
