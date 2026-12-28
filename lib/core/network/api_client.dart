import 'package:dio/dio.dart';

import '../config/app_config.dart';
import '../storage/token_storage.dart';
import 'api_error.dart';
import 'auth_interceptor.dart';
import 'retry_interceptor.dart';

/// Configured HTTP client wrapping the LMS REST API response envelope.
class ApiClient {
  ApiClient({
    required TokenStorage tokenStorage,
    required Future<void> Function(StoredSession session) onTokenRefreshed,
    required Future<void> Function() onSessionExpired,
    String? baseUrl,
  }) {
    _dio = Dio(
      BaseOptions(
        baseUrl: baseUrl ?? AppConfig.apiBaseUrl,
        connectTimeout: AppConfig.connectTimeout,
        receiveTimeout: AppConfig.receiveTimeout,
        sendTimeout: AppConfig.sendTimeout,
        headers: const {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        },
      ),
    );

    _authInterceptor = AuthInterceptor(
      tokenStorage: tokenStorage,
      retryDio: _dio,
      onTokenRefreshed: onTokenRefreshed,
      onSessionExpired: onSessionExpired,
    );

    // RetryInterceptor runs before AuthInterceptor on error propagation order:
    // adding Auth first means 401 refresh happens cleanly before transient retries.
    _dio.interceptors.addAll([
      _authInterceptor,
      RetryInterceptor(dio: _dio),
    ]);
  }

  late final Dio _dio;
  late final AuthInterceptor _authInterceptor;

  Dio get dio => _dio;

  Future<StoredSession?> refreshSessionNow() =>
      _authInterceptor.refreshSessionNow();

  Future<T> get<T>(
    String path, {
    Map<String, dynamic>? queryParameters,
    bool skipAuth = false,
  }) async {
    return _request(
      () => _dio.get<dynamic>(
        path,
        queryParameters: queryParameters,
        options: Options(extra: {'skipAuth': skipAuth}),
      ),
    );
  }

  /// Fetches a paginated list endpoint returning both `data` and `meta`.
  Future<({dynamic data, Map<String, dynamic>? meta})> getWithMeta(
    String path, {
    Map<String, dynamic>? queryParameters,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        path,
        queryParameters: queryParameters,
      );
      final body = response.data;
      if (body is Map<String, dynamic>) {
        return (
          data: body['data'],
          meta: body['meta'] as Map<String, dynamic>?,
        );
      }
      return (data: body, meta: null);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<T> post<T>(
    String path, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool skipAuth = false,
    bool idempotent = false,
  }) async {
    return _request(
      () => _dio.post<dynamic>(
        path,
        data: data,
        queryParameters: queryParameters,
        options: Options(
          extra: {'skipAuth': skipAuth, 'idempotent': idempotent},
        ),
      ),
    );
  }

  Future<T> put<T>(
    String path, {
    Object? data,
  }) async {
    return _request(
      () => _dio.put<dynamic>(path, data: data),
    );
  }

  Future<T> patch<T>(
    String path, {
    Object? data,
  }) async {
    return _request(
      () => _dio.patch<dynamic>(path, data: data),
    );
  }

  Future<void> delete(String path) async {
    try {
      await _dio.delete<dynamic>(path);
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }

  Future<T> _request<T>(Future<Response<dynamic>> Function() call) async {
    try {
      final response = await call();
      if (response.statusCode == 204 || response.data == null) {
        return null as T;
      }
      final body = response.data;
      if (body is Map<String, dynamic> && body.containsKey('data')) {
        return body['data'] as T;
      }
      return body as T;
    } on DioException catch (e) {
      throw ApiException.fromDio(e);
    }
  }
}
