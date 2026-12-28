import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Persisted session credentials and lightweight user profile cache so the app
/// can bootstrap offline without forcing a network round-trip.
class StoredSession {
  const StoredSession({
    required this.accessToken,
    required this.refreshToken,
    required this.accessTokenExpiresAt,
    required this.sessionId,
    this.userJson,
  });

  final String accessToken;
  final String refreshToken;
  final DateTime accessTokenExpiresAt;
  final String sessionId;
  final Map<String, dynamic>? userJson;

  bool get isAccessTokenExpired =>
      DateTime.now().toUtc().isAfter(
        accessTokenExpiresAt.subtract(const Duration(seconds: 30)),
      );

  StoredSession copyWith({
    String? accessToken,
    String? refreshToken,
    DateTime? accessTokenExpiresAt,
    String? sessionId,
    Map<String, dynamic>? userJson,
  }) {
    return StoredSession(
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      accessTokenExpiresAt: accessTokenExpiresAt ?? this.accessTokenExpiresAt,
      sessionId: sessionId ?? this.sessionId,
      userJson: userJson ?? this.userJson,
    );
  }
}

abstract class TokenStorage {
  Future<StoredSession?> readSession();
  Future<void> saveSession(StoredSession session);
  Future<void> clear();
}

class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _keyAccess = 'auth_access_token';
  static const _keyRefresh = 'auth_refresh_token';
  static const _keyExpires = 'auth_access_expires_at';
  static const _keySessionId = 'auth_session_id';
  static const _keyUser = 'auth_cached_user';

  @override
  Future<StoredSession?> readSession() async {
    try {
      final access = await _storage.read(key: _keyAccess);
      final refresh = await _storage.read(key: _keyRefresh);
      final expiresRaw = await _storage.read(key: _keyExpires);
      final sessionId = await _storage.read(key: _keySessionId);

      if (access == null ||
          refresh == null ||
          expiresRaw == null ||
          sessionId == null) {
        return null;
      }

      final expiresAt = DateTime.tryParse(expiresRaw);
      if (expiresAt == null) return null;

      Map<String, dynamic>? userJson;
      final userRaw = await _storage.read(key: _keyUser);
      if (userRaw != null && userRaw.isNotEmpty) {
        final decoded = jsonDecode(userRaw);
        if (decoded is Map<String, dynamic>) {
          userJson = decoded;
        }
      }

      return StoredSession(
        accessToken: access,
        refreshToken: refresh,
        accessTokenExpiresAt: expiresAt,
        sessionId: sessionId,
        userJson: userJson,
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> saveSession(StoredSession session) async {
    await Future.wait([
      _storage.write(key: _keyAccess, value: session.accessToken),
      _storage.write(key: _keyRefresh, value: session.refreshToken),
      _storage.write(
        key: _keyExpires,
        value: session.accessTokenExpiresAt.toUtc().toIso8601String(),
      ),
      _storage.write(key: _keySessionId, value: session.sessionId),
      if (session.userJson != null)
        _storage.write(key: _keyUser, value: jsonEncode(session.userJson)),
    ]);
  }

  @override
  Future<void> clear() async {
    await Future.wait([
      _storage.delete(key: _keyAccess),
      _storage.delete(key: _keyRefresh),
      _storage.delete(key: _keyExpires),
      _storage.delete(key: _keySessionId),
      _storage.delete(key: _keyUser),
    ]);
  }
}
