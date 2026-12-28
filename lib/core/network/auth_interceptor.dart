import 'dart:async';

import 'package:dio/dio.dart';

import '../config/app_config.dart';
import '../storage/token_storage.dart';
import 'api_error.dart';

/// Attaches the Bearer access token and coordinates single-flight token refresh.
///
/// The backend enforces single-use refresh token rotation (`REFRESH_TOKEN_REUSED`
/// revokes the entire session). Using a shared [_refreshCompleter] ensures that
/// if multiple parallel calls receive `401 TOKEN_EXPIRED`, only one `/auth/refresh`
/// request is sent while the others wait for the new token pair.
class AuthInterceptor extends Interceptor {
  AuthInterceptor({
    required TokenStorage tokenStorage,
    required Dio retryDio,
    required Future<void> Function(StoredSession session) onTokenRefreshed,
    required Future<void> Function() onSessionExpired,
  })  : _tokenStorage = tokenStorage,
        _retryDio = retryDio,
        _onTokenRefreshed = onTokenRefreshed,
        _onSessionExpired = onSessionExpired;

  final TokenStorage _tokenStorage;
  final Dio _retryDio;
  final Future<void> Function(StoredSession session) _onTokenRefreshed;
  final Future<void> Function() _onSessionExpired;

  Completer<StoredSession?>? _refreshCompleter;

  static const _retriedKey = '_auth_retried';

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.extra['skipAuth'] == true) {
      return handler.next(options);
    }

    var session = await _tokenStorage.readSession();
    if (session != null && session.isAccessTokenExpired) {
      session = await _refreshSingleFlight() ?? session;
    }
    if (session != null) {
      options.headers['Authorization'] = 'Bearer ${session.accessToken}';
    }
    handler.next(options);
  }

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final options = err.requestOptions;
    if (options.extra['skipAuth'] == true ||
        options.extra[_retriedKey] == true) {
      return handler.next(err);
    }

    final apiErr = ApiException.fromDio(err);

    if (apiErr.isAuthInvalid) {
      // Only expire the active session if this error belongs to the current
      // access token (prevents a stale pre-login/pre-refresh 401 from killing
      // a newly established session).
      final sentHeader = options.headers['Authorization']?.toString();
      final latest = await _tokenStorage.readSession();
      final currentHeader =
          latest != null ? 'Bearer ${latest.accessToken}' : null;
      if (latest != null &&
          (sentHeader == null || sentHeader == currentHeader)) {
        await _onSessionExpired();
      }
      return handler.next(err);
    }

    if (err.response?.statusCode == 401 && apiErr.isTokenExpired) {
      final refreshed = await _refreshSingleFlight();
      if (refreshed == null) {
        return handler.next(err);
      }

      // Retry the original request once with the fresh access token.
      options.headers['Authorization'] = 'Bearer ${refreshed.accessToken}';
      options.extra[_retriedKey] = true;

      try {
        final response = await _retryDio.fetch<dynamic>(options);
        return handler.resolve(response);
      } on DioException catch (retryErr) {
        return handler.next(retryErr);
      }
    }

    handler.next(err);
  }

  /// Exposes single-flight refresh so WebSocket auth recovery can share the
  /// exact same rotation lock as HTTP calls.
  Future<StoredSession?> refreshSessionNow() => _refreshSingleFlight();

  Future<StoredSession?> _refreshSingleFlight() async {
    if (_refreshCompleter != null) {
      return _refreshCompleter!.future;
    }

    final completer = Completer<StoredSession?>();
    _refreshCompleter = completer;

    try {
      final current = await _tokenStorage.readSession();
      if (current == null) {
        completer.complete(null);
        return null;
      }

      // Use a bare Dio instance so this call never re-enters AuthInterceptor.
      final refreshDio = Dio(
        BaseOptions(
          baseUrl: AppConfig.apiBaseUrl,
          connectTimeout: AppConfig.connectTimeout,
          receiveTimeout: AppConfig.receiveTimeout,
          headers: const {'Content-Type': 'application/json'},
        ),
      );

      final response = await refreshDio.post<Map<String, dynamic>>(
        '/auth/refresh',
        data: {'refreshToken': current.refreshToken},
      );

      final data = response.data?['data'] as Map<String, dynamic>?;
      if (data == null) {
        await _onSessionExpired();
        completer.complete(null);
        return null;
      }

      final updated = current.copyWith(
        accessToken: data['accessToken'] as String,
        refreshToken: data['refreshToken'] as String,
        accessTokenExpiresAt:
            DateTime.parse(data['accessTokenExpiresAt'] as String),
        sessionId: data['sessionId'] as String? ?? current.sessionId,
      );

      await _tokenStorage.saveSession(updated);
      await _onTokenRefreshed(updated);
      completer.complete(updated);
      return updated;
    } on DioException catch (e) {
      final apiErr = ApiException.fromDio(e);
      if (apiErr.isAuthInvalid || e.response?.statusCode == 401) {
        await _onSessionExpired();
      }
      completer.complete(null);
      return null;
    } catch (_) {
      completer.complete(null);
      return null;
    } finally {
      _refreshCompleter = null;
    }
  }
}
