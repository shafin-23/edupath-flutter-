import '../../../core/media/download_manager.dart';
import '../../../core/network/api_client.dart';
import '../../../core/network/ws_client.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/storage/token_storage.dart';
import 'auth_models.dart';

/// Handles student authentication, token persistence, and clean logout teardown.
class AuthRepository {
  AuthRepository({
    required ApiClient api,
    required TokenStorage tokenStorage,
    required AppDatabase db,
    required WsClient wsClient,
    required DownloadManager downloadManager,
  })  : _api = api,
        _tokenStorage = tokenStorage,
        _db = db,
        _wsClient = wsClient,
        _downloadManager = downloadManager;

  final ApiClient _api;
  final TokenStorage _tokenStorage;
  final AppDatabase _db;
  final WsClient _wsClient;
  final DownloadManager _downloadManager;

  Future<UserProfile> login({
    required String email,
    required String password,
  }) async {
    final data = await _api.post<Map<String, dynamic>>(
      '/auth/login',
      data: {'email': email.trim(), 'password': password},
      skipAuth: true,
    );
    return _persistAuthResult(data);
  }

  Future<UserProfile> register({
    required String name,
    required String email,
    required String password,
  }) async {
    final data = await _api.post<Map<String, dynamic>>(
      '/auth/register',
      data: {
        'name': name.trim(),
        'email': email.trim(),
        'password': password,
      },
      skipAuth: true,
    );
    return _persistAuthResult(data);
  }

  Future<UserProfile?> restoreCachedUser() async {
    final session = await _tokenStorage.readSession();
    if (session == null) return null;

    if (session.userJson != null) {
      return UserProfile.fromJson(session.userJson!);
    }

    // Fallback if tokens exist without cached user payload.
    try {
      return await fetchMe();
    } catch (_) {
      return null;
    }
  }

  Future<UserProfile> fetchMe() async {
    final data = await _api.get<Map<String, dynamic>>('/me');
    final user = UserProfile.fromJson(data);
    final existing = await _tokenStorage.readSession();
    if (existing != null) {
      await _tokenStorage.saveSession(existing.copyWith(userJson: user.toJson()));
    }
    return user;
  }

  Future<List<ActiveSessionInfo>> listSessions() async {
    final current = await _tokenStorage.readSession();
    final raw = await _api.get<List<dynamic>>('/auth/sessions');
    return raw
        .whereType<Map<String, dynamic>>()
        .map(
          (item) => ActiveSessionInfo.fromJson(
            item,
            currentSessionId: current?.sessionId,
          ),
        )
        .toList();
  }

  Future<void> revokeSession(String sessionId) async {
    await _api.delete('/auth/sessions/$sessionId');
  }

  /// Logs out this device and clears all user-scoped local state.
  ///
  /// The backend's sync cursor belongs strictly to a single user, so we always
  /// wipe SQLite and downloaded media even if the remote logout call fails
  /// (e.g., when logging out while offline).
  Future<void> logout({bool callServer = true}) async {
    if (callServer) {
      try {
        await _api.post<void>('/auth/logout');
      } catch (_) {
        // Proceed with local teardown regardless of network availability.
      }
    }

    await _wsClient.disconnect();
    await _tokenStorage.clear();
    await _downloadManager.clearAllDownloads();
    await _db.clearAllUserData();
  }

  Future<UserProfile> _persistAuthResult(Map<String, dynamic> data) async {
    final user = UserProfile.fromJson(data['user'] as Map<String, dynamic>);

    // Clear any leftover rows from a previous account before storing the new session.
    await _db.clearAllUserData();

    await _tokenStorage.saveSession(
      StoredSession(
        accessToken: data['accessToken'] as String,
        refreshToken: data['refreshToken'] as String,
        accessTokenExpiresAt:
            DateTime.parse(data['accessTokenExpiresAt'] as String),
        sessionId: data['sessionId'] as String,
        userJson: user.toJson(),
      ),
    );
    return user;
  }
}
