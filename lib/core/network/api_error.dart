import 'package:dio/dio.dart';

/// Structured error mapped from backend `{ success: false, error: {...} }`
/// responses or local transport failures (offline, timeout, cancellation).
class ApiException implements Exception {
  const ApiException({
    required this.code,
    required this.message,
    this.statusCode,
    this.requestId,
    this.fieldErrors = const {},
    this.retryAfterSeconds,
    this.isNetworkError = false,
  });

  final String code;
  final String message;
  final int? statusCode;
  final String? requestId;
  final Map<String, String> fieldErrors;
  final int? retryAfterSeconds;
  final bool isNetworkError;

  bool get isAuthInvalid =>
      code == 'TOKEN_MISSING' ||
      code == 'TOKEN_INVALID' ||
      code == 'SESSION_REVOKED' ||
      code == 'REFRESH_TOKEN_INVALID' ||
      code == 'REFRESH_TOKEN_REUSED';

  bool get isTokenExpired => code == 'TOKEN_EXPIRED';
  bool get isMediaUrlExpired => code == 'MEDIA_URL_EXPIRED';
  bool get isRateLimited => statusCode == 429 || code == 'RATE_LIMITED';
  bool get isNotEnrolled => code == 'NOT_ENROLLED' || code == 'FORBIDDEN';
  bool get isPaymentRequired => statusCode == 402 || code == 'PAYMENT_REQUIRED';
  bool get isInvalidCursor => code == 'INVALID_CURSOR';
  bool get isAttemptClosed => code == 'ATTEMPT_CLOSED';
  bool get isFeatureNotConfigured =>
      statusCode == 503 || code == 'FEATURE_NOT_CONFIGURED';

  /// Translates low-level error codes into calm, actionable copy for students.
  String get userMessage {
    if (isNetworkError) {
      return 'Unable to reach the server right now. Check your connection and try again.';
    }
    if (isRateLimited) {
      final wait = retryAfterSeconds;
      if (wait != null && wait > 0) {
        return 'Too many requests. Please wait $wait seconds and try again.';
      }
      return 'Too many requests right now. Please try again in a moment.';
    }
    if (statusCode != null && statusCode! >= 500) {
      return 'Our servers are having a brief hiccup. Your local progress is safe — please try again.';
    }
    return message;
  }

  factory ApiException.fromDio(DioException err) {
    if (err.error is ApiException) {
      return err.error! as ApiException;
    }

    switch (err.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.transformTimeout:
        return const ApiException(
          code: 'TIMEOUT',
          message: 'The request timed out on a slow connection.',
          isNetworkError: true,
        );
      case DioExceptionType.connectionError:
      case DioExceptionType.unknown:
        return const ApiException(
          code: 'NETWORK_ERROR',
          message: 'No internet connection.',
          isNetworkError: true,
        );
      case DioExceptionType.cancel:
        return const ApiException(
          code: 'CANCELLED',
          message: 'Request cancelled.',
        );
      case DioExceptionType.badCertificate:
        return const ApiException(
          code: 'SSL_ERROR',
          message: 'Could not verify server security certificate.',
          isNetworkError: true,
        );
      case DioExceptionType.badResponse:
        return ApiException.fromResponse(err.response);
    }
  }

  factory ApiException.fromResponse(Response<dynamic>? response) {
    final status = response?.statusCode;
    final retryAfterHeader = response?.headers.value('retry-after');
    final retryAfter = retryAfterHeader != null
        ? int.tryParse(retryAfterHeader.trim())
        : null;

    final body = response?.data;
    if (body is Map<String, dynamic>) {
      final errorObj = body['error'];
      if (errorObj is Map<String, dynamic>) {
        final fieldErrors = <String, String>{};
        final details = errorObj['details'];
        if (details is List) {
          for (final item in details) {
            if (item is Map<String, dynamic>) {
              final field = item['field']?.toString();
              final msg = item['message']?.toString();
              if (field != null && msg != null) {
                fieldErrors[field] = msg;
              }
            }
          }
        }

        return ApiException(
          code: errorObj['code']?.toString() ?? 'HTTP_${status ?? 0}',
          message: errorObj['message']?.toString() ?? 'Something went wrong.',
          statusCode: status,
          requestId: errorObj['requestId']?.toString(),
          fieldErrors: fieldErrors,
          retryAfterSeconds: retryAfter,
        );
      }
    }

    return ApiException(
      code: 'HTTP_${status ?? 0}',
      message: response?.statusMessage ?? 'Unexpected server response.',
      statusCode: status,
      retryAfterSeconds: retryAfter,
    );
  }

  @override
  String toString() => 'ApiException($code, status=$statusCode): $message';
}
