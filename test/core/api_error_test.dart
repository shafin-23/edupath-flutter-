import 'package:dio/dio.dart';
import 'package:edupath/core/network/api_error.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses VALIDATION_ERROR field details from backend error envelope', () {
    final response = Response<Map<String, dynamic>>(
      requestOptions: RequestOptions(path: '/auth/register'),
      statusCode: 422,
      data: {
        'success': false,
        'error': {
          'code': 'VALIDATION_ERROR',
          'message': 'Some fields are invalid',
          'requestId': 'req-123',
          'details': [
            {'field': 'email', 'message': 'Invalid email address'},
            {'field': 'password', 'message': 'Too short'},
          ],
        },
      },
    );

    final error = ApiException.fromResponse(response);

    expect(error.code, 'VALIDATION_ERROR');
    expect(error.statusCode, 422);
    expect(error.fieldErrors['email'], 'Invalid email address');
    expect(error.fieldErrors['password'], 'Too short');
  });

  test('parses Retry-After header on 429 RATE_LIMITED responses', () {
    final response = Response<Map<String, dynamic>>(
      requestOptions: RequestOptions(path: '/courses'),
      statusCode: 429,
      headers: Headers.fromMap({
        'retry-after': ['7'],
      }),
      data: {
        'success': false,
        'error': {
          'code': 'RATE_LIMITED',
          'message': 'Slow down',
          'requestId': 'req-429',
        },
      },
    );

    final error = ApiException.fromResponse(response);

    expect(error.isRateLimited, isTrue);
    expect(error.retryAfterSeconds, 7);
    expect(error.userMessage, contains('7 seconds'));
  });

  test('flags SESSION_REVOKED and REFRESH_TOKEN_REUSED as invalid auth', () {
    const revoked = ApiException(code: 'SESSION_REVOKED', message: 'Revoked');
    const reused = ApiException(code: 'REFRESH_TOKEN_REUSED', message: 'Reused');
    const expired = ApiException(code: 'TOKEN_EXPIRED', message: 'Expired');

    expect(revoked.isAuthInvalid, isTrue);
    expect(reused.isAuthInvalid, isTrue);
    expect(expired.isTokenExpired, isTrue);
    expect(expired.isAuthInvalid, isFalse);
  });
}
