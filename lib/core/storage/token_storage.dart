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

  Map<String, dynamic> toJson() => {
        'accessToken': accessToken,
        'refreshToken': refreshToken,
        'accessTokenExpiresAt': accessTokenExpiresAt.toUtc().toIso8601String(),
        'sessionId': sessionId,
        'userJson': ?userJson,
      };

  static StoredSession? fromJson(Map<String, dynamic> json) {
    final access = json['accessToken'] as String?;
    final refresh = json['refreshToken'] as String?;
    final expiresRaw = json['accessTokenExpiresAt'] as String?;
    final sessionId = json['sessionId'] as String?;
    if (access == null ||
        refresh == null ||
        expiresRaw == null ||
        sessionId == null) {
      return null;
    }
    final expiresAt = DateTime.tryParse(expiresRaw);
    if (expiresAt == null) return null;

    final rawUser = json['userJson'];
    return StoredSession(
      accessToken: access,
      refreshToken: refresh,
      accessTokenExpiresAt: expiresAt,
      sessionId: sessionId,
      userJson: rawUser is Map<String, dynamic> ? rawUser : null,
    );
  }
}

abstract class TokenStorage {
  Future<StoredSession?> readSession();
  Future<void> saveSession(StoredSession session);
  Future<void> clear();
}

/// Secure session store using a single atomic key + in-memory cache.
///
/// Writing all session fields as one JSON payload avoids concurrent WebCrypto
/// key-generation races on Chrome's first login and prevents partial token
/// writes if the OS kills the app mid-rotation.
class SecureTokenStorage implements TokenStorage {
  SecureTokenStorage([FlutterSecureStorage? storage])
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _keySession = 'auth_session_v1';

  StoredSession? _cached;
  bool _hasLoaded = false;

  @override
  Future<StoredSession?> readSession() async {
    if (_hasLoaded) return _cached;

    try {
      final raw = await _storage.read(key: _keySession);
      if (raw == null || raw.isEmpty) {
        _cached = null;
        _hasLoaded = true;
        return null;
      }

      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        _cached = StoredSession.fromJson(decoded);
      } else {
        _cached = null;
      }
      _hasLoaded = true;
      return _cached;
    } catch (_) {
      // If an older or corrupted encrypted entry exists, clear it cleanly so
      // the next sign-in starts fresh without failing decryption.
      try {
        await _storage.delete(key: _keySession);
      } catch (_) {}
      _cached = null;
      _hasLoaded = true;
      return null;
    }
  }

  @override
  Future<void> saveSession(StoredSession session) async {
    _cached = session;
    _hasLoaded = true;
    await _storage.write(
      key: _keySession,
      value: jsonEncode(session.toJson()),
    );
  }

  @override
  Future<void> clear() async {
    _cached = null;
    _hasLoaded = true;
    try {
      await _storage.delete(key: _keySession);
    } catch (_) {}
  }
}
