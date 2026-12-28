import 'package:edupath/core/network/api_client.dart';
import 'package:edupath/core/network/api_error.dart';
import 'package:edupath/core/network/connectivity_service.dart';
import 'package:edupath/core/storage/app_database.dart';
import 'package:edupath/core/sync/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockApiClient extends Mock implements ApiClient {}

class _MockConnectivity extends Mock implements ConnectivityService {}

void main() {
  late AppDatabase db;
  late _MockApiClient api;
  late _MockConnectivity connectivity;
  late SyncEngine engine;

  setUp(() async {
    db = await AppDatabaseFactory.openInMemory();
    api = _MockApiClient();
    connectivity = _MockConnectivity();
    engine = SyncEngine(db: db, api: api, connectivity: connectivity);

    when(() => connectivity.checkOnline()).thenAnswer((_) async => true);
  });

  tearDown(() async {
    await db.close();
  });

  test('pushes queued offline mutations and pulls paginated deltas atomically',
      () async {
    await db.enqueueMutation(
      mutationId: 'm-1',
      type: 'progress.upsert',
      entityId: 'lesson-1',
      payload: {
        'lessonId': 'lesson-1',
        'positionSeconds': 95,
        'completed': false,
        'clientUpdatedAt': '2026-01-01T10:00:00Z',
      },
    );

    when(
      () => api.post<Map<String, dynamic>>(
        '/sync/push',
        data: any(named: 'data'),
        idempotent: true,
      ),
    ).thenAnswer(
      (_) async => {
        'results': [
          {
            'mutationId': 'm-1',
            'status': 'applied',
            'duplicate': false,
            'record': {
              'id': 'prog-1',
              'lessonId': 'lesson-1',
              'positionSeconds': 95,
              'status': 'in_progress',
              'rev': 2,
              'clientUpdatedAt': '2026-01-01T10:00:00Z',
              'updatedAt': '2026-01-01T10:00:01Z',
            },
            'error': null,
          },
        ],
      },
    );

    var pullCalls = 0;
    when(
      () => api.get<Map<String, dynamic>>(
        '/sync/pull',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer((_) async {
      pullCalls++;
      if (pullCalls == 1) {
        return {
          'changes': [
            {
              'entity': 'course',
              'id': 'course-1',
              'op': 'upsert',
              'record': {
                'id': 'course-1',
                'title': 'Physics 101',
                'description': 'Mechanics basics',
                'category': 'Science',
                'level': 'beginner',
                'status': 'published',
                'thumbnailUrl': null,
                'instructorId': 'inst-1',
                'instructorName': 'Dr. Karim',
                'lessonCount': 10,
                'studentCount': 40,
                'price': 0,
                'ratingAverage': 4.8,
                'ratingCount': 12,
                'rev': 1,
                'createdAt': '2026-01-01T00:00:00Z',
                'updatedAt': '2026-01-01T00:00:00Z',
              },
            },
          ],
          'cursor': 'cur-page-1',
          'hasMore': true,
        };
      }
      return {
        'changes': [],
        'cursor': 'cur-page-2',
        'hasMore': false,
      };
    });

    final result = await engine.syncAll();

    expect(result.pushedCount, 1);
    expect(result.pulledCount, 1);
    expect(await db.getPendingMutationCount(), 0);
    expect(await db.getSyncMeta('cursor'), 'cur-page-2');

    final courses = await db.queryCatalogCourses();
    expect(courses.length, 1);
    expect(courses.first['title'], 'Physics 101');
  });

  test('rolls back local enrollment when push returns rejected', () async {
    await db.upsertEnrollment({
      'id': 'local-enr-c1',
      'courseId': 'c1',
      'rev': 0,
      'createdAt': '2026-01-01T00:00:00Z',
      'updatedAt': '2026-01-01T00:00:00Z',
    });
    await db.enqueueMutation(
      mutationId: 'm-reject',
      type: 'enrollment.upsert',
      entityId: 'c1',
      payload: {'courseId': 'c1'},
    );

    when(
      () => api.post<Map<String, dynamic>>(
        '/sync/push',
        data: any(named: 'data'),
        idempotent: true,
      ),
    ).thenAnswer(
      (_) async => {
        'results': [
          {
            'mutationId': 'm-reject',
            'status': 'rejected',
            'duplicate': false,
            'record': null,
            'error': {
              'code': 'PAYMENT_REQUIRED',
              'message': 'This course requires payment.',
            },
          },
        ],
      },
    );

    when(
      () => api.get<Map<String, dynamic>>(
        '/sync/pull',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer(
      (_) async => {'changes': [], 'cursor': 'cur-1', 'hasMore': false},
    );

    final result = await engine.syncAll();

    expect(result.rejectedMessages, ['This course requires payment.']);
    expect(await db.getPendingMutationCount(), 0);
    expect(await db.queryEnrolledCourses(), isEmpty);
  });

  test('recovers automatically from INVALID_CURSOR by resetting and re-pulling',
      () async {
    await db.setSyncMeta('cursor', 'stale-cursor');

    var attempts = 0;
    when(
      () => api.get<Map<String, dynamic>>(
        '/sync/pull',
        queryParameters: any(named: 'queryParameters'),
      ),
    ).thenAnswer((invocation) async {
      attempts++;
      final qp =
          invocation.namedArguments[#queryParameters] as Map<String, dynamic>;
      if (attempts == 1) {
        expect(qp['cursor'], 'stale-cursor');
        throw const ApiException(
          code: 'INVALID_CURSOR',
          message: 'Cursor expired',
          statusCode: 400,
        );
      }
      expect(qp.containsKey('cursor'), isFalse);
      return {'changes': [], 'cursor': 'fresh-cursor', 'hasMore': false};
    });

    await engine.syncAll();

    expect(attempts, 2);
    expect(await db.getSyncMeta('cursor'), 'fresh-cursor');
  });

  test('skips network calls cleanly when offline', () async {
    when(() => connectivity.checkOnline()).thenAnswer((_) async => false);

    final result = await engine.syncAll();
    expect(result.pushedCount, 0);
    expect(result.pulledCount, 0);
    verifyNever(
      () => api.get<Map<String, dynamic>>(
        any(),
        queryParameters: any(named: 'queryParameters'),
      ),
    );
  });
}
