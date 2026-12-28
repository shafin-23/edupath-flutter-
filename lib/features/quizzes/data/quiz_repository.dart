import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_client.dart';
import '../../../core/network/api_error.dart';
import '../../../core/providers.dart';
import '../../../core/storage/app_database.dart';
import 'quiz_models.dart';

final quizRepositoryProvider = Provider<QuizRepository>((ref) {
  return QuizRepository(
    api: ref.watch(apiClientProvider),
    db: ref.watch(appDatabaseProvider),
  );
});

final courseQuizzesProvider =
    FutureProvider.family<List<QuizSummary>, String>((ref, courseId) async {
  return ref.watch(quizRepositoryProvider).listQuizzes(courseId);
});

/// Quiz repository designed to protect students from losing exam progress on
/// sudden disconnects, app restarts, or accidental back-presses.
class QuizRepository {
  QuizRepository({
    required ApiClient api,
    required AppDatabase db,
  })  : _api = api,
        _db = db;

  final ApiClient _api;
  final AppDatabase _db;

  Future<List<QuizSummary>> listQuizzes(String courseId) async {
    final raw = await _api.get<List<dynamic>>('/courses/$courseId/quizzes');
    return raw
        .whereType<Map<String, dynamic>>()
        .map(QuizSummary.fromJson)
        .toList();
  }

  /// Starts a new attempt or resumes an active in-progress attempt on the server,
  /// merging any unsaved local draft answers captured before a network dropout.
  Future<({QuizAttemptDetail attempt, bool restoredLocalDraft})>
      startOrResumeAttempt(String quizId) async {
    final data = await _api.post<Map<String, dynamic>>(
      '/quizzes/$quizId/attempts',
    );
    final attempt = QuizAttemptDetail.fromJson(data);

    if (attempt.isSubmitted) {
      await _db.deleteQuizDraft(attempt.id);
      return (attempt: attempt, restoredLocalDraft: false);
    }

    final localDraft = await _db.getQuizDraft(attempt.id);
    if (localDraft == null || localDraft.isEmpty) {
      return (attempt: attempt, restoredLocalDraft: false);
    }

    final merged = Map<String, List<int>>.from(attempt.answers);
    var changed = false;
    for (final entry in localDraft.entries) {
      if (entry.value.isNotEmpty) {
        merged[entry.key] = entry.value;
        changed = true;
      }
    }

    final mergedAttempt = QuizAttemptDetail(
      id: attempt.id,
      quizId: attempt.quizId,
      status: attempt.status,
      startedAt: attempt.startedAt,
      expiresAt: attempt.expiresAt,
      submittedAt: attempt.submittedAt,
      serverTime: attempt.serverTime,
      score: attempt.score,
      totalPoints: attempt.totalPoints,
      percent: attempt.percent,
      passed: attempt.passed,
      answers: merged,
      questions: attempt.questions,
    );

    return (attempt: mergedAttempt, restoredLocalDraft: changed);
  }

  /// Writes answers to SQLite first, then pushes them to `PUT /attempts/{id}/answers`.
  ///
  /// Returns `true` if synced to server, or `false` if preserved locally only
  /// due to a temporary network interruption.
  Future<bool> saveAnswersDraft({
    required String attemptId,
    required String quizId,
    required Map<String, List<int>> answers,
  }) async {
    await _db.saveQuizDraft(
      attemptId: attemptId,
      quizId: quizId,
      answers: answers,
    );

    try {
      await _api.put<Map<String, dynamic>>(
        '/attempts/$attemptId/answers',
        data: _formatAnswersPayload(answers),
      );
      return true;
    } on ApiException catch (e) {
      if (e.isNetworkError) return false;
      rethrow;
    }
  }

  /// Submits the attempt. If the server responds with `409 ATTEMPT_CLOSED`
  /// (e.g. timer expired while reconnecting), fetches the graded result cleanly.
  Future<QuizAttemptDetail> submitAttempt({
    required String attemptId,
    required Map<String, List<int>> answers,
  }) async {
    try {
      final data = await _api.post<Map<String, dynamic>>(
        '/attempts/$attemptId/submit',
        data: _formatAnswersPayload(answers),
      );
      await _db.deleteQuizDraft(attemptId);
      return QuizAttemptDetail.fromJson(data);
    } on ApiException catch (e) {
      if (e.isAttemptClosed) {
        final existing =
            await _api.get<Map<String, dynamic>>('/attempts/$attemptId');
        await _db.deleteQuizDraft(attemptId);
        return QuizAttemptDetail.fromJson(existing);
      }
      rethrow;
    }
  }

  Map<String, dynamic> _formatAnswersPayload(Map<String, List<int>> answers) {
    return {
      'answers': answers.entries
          .where((e) => e.value.isNotEmpty)
          .map(
            (e) => {
              'questionId': e.key,
              'selected': e.value,
            },
          )
          .toList(),
    };
  }
}
