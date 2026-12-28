import 'dart:math';

import 'package:dio/dio.dart';

import 'api_error.dart';

/// Retries transient failures (5xx, network timeouts, and 429 rate limits)
/// with bounded exponential backoff.
///
/// Only safe/idempotent methods (`GET`, `PUT`, `DELETE`) or requests explicitly
/// tagged with `extra['idempotent'] = true` (such as `/sync/push`, which uses
/// client-generated `mutationId`s) are retried automatically.
class RetryInterceptor extends Interceptor {
  RetryInterceptor({
    required Dio dio,
    this.maxRetries = 2,
  }) : _dio = dio;

  final Dio _dio;
  final int maxRetries;
  final _rng = Random();

  static const _attemptKey = '_retry_attempt';

  @override
  Future<void> onError(
    DioException err,
    ErrorInterceptorHandler handler,
  ) async {
    final options = err.requestOptions;
    final attempt = (options.extra[_attemptKey] as int?) ?? 0;

    if (attempt >= maxRetries || !_isRetryable(err, options)) {
      return handler.next(err);
    }

    final delay = _computeDelay(err, attempt);
    await Future<void>.delayed(delay);

    options.extra[_attemptKey] = attempt + 1;

    try {
      final response = await _dio.fetch<dynamic>(options);
      return handler.resolve(response);
    } on DioException catch (retryErr) {
      return handler.next(retryErr);
    }
  }

  bool _isRetryable(DioException err, RequestOptions options) {
    final method = options.method.toUpperCase();
    final isSafeMethod =
        method == 'GET' || method == 'PUT' || method == 'DELETE';
    final isExplicitIdempotent = options.extra['idempotent'] == true;

    if (!isSafeMethod && !isExplicitIdempotent) {
      return false;
    }

    if (err.type == DioExceptionType.connectionTimeout ||
        err.type == DioExceptionType.receiveTimeout ||
        err.type == DioExceptionType.sendTimeout) {
      return true;
    }

    final status = err.response?.statusCode;
    if (status == 429) return true;
    if (status == 500 || status == 502 || status == 504) return true;

    // 503 FEATURE_NOT_CONFIGURED means a server feature flag is off — never retry.
    if (status == 503) {
      final apiErr = ApiException.fromResponse(err.response);
      return !apiErr.isFeatureNotConfigured;
    }

    return false;
  }

  Duration _computeDelay(DioException err, int attempt) {
    if (err.response?.statusCode == 429) {
      final apiErr = ApiException.fromResponse(err.response);
      final retryAfter = apiErr.retryAfterSeconds;
      if (retryAfter != null && retryAfter > 0) {
        return Duration(seconds: min(retryAfter, 10));
      }
    }

    // 600ms, 1400ms (+ small jitter) keeps UI responsive while absorbing blips.
    final baseMs = 600 * pow(2, attempt).toInt();
    final jitterMs = _rng.nextInt(250);
    return Duration(milliseconds: baseMs + jitterMs);
  }
}
