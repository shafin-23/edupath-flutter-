/// Summary row from `GET /courses/{id}/quizzes`.
class QuizSummary {
  const QuizSummary({
    required this.id,
    required this.courseId,
    required this.title,
    required this.description,
    required this.passPercent,
    required this.questionCount,
    required this.totalPoints,
    required this.attemptsUsed,
    required this.passed,
    this.timeLimitSeconds,
    this.maxAttempts,
    this.bestPercent,
  });

  final String id;
  final String courseId;
  final String title;
  final String description;
  final int? timeLimitSeconds;
  final int passPercent;
  final int? maxAttempts;
  final int questionCount;
  final int totalPoints;
  final int attemptsUsed;
  final int? bestPercent;
  final bool passed;

  bool get hasAttemptsRemaining =>
      maxAttempts == null || attemptsUsed < maxAttempts!;

  factory QuizSummary.fromJson(Map<String, dynamic> json) {
    return QuizSummary(
      id: json['id'] as String,
      courseId: json['courseId'] as String,
      title: json['title'] as String? ?? '',
      description: json['description'] as String? ?? '',
      timeLimitSeconds: (json['timeLimitSeconds'] as num?)?.toInt(),
      passPercent: (json['passPercent'] as num?)?.toInt() ?? 0,
      maxAttempts: (json['maxAttempts'] as num?)?.toInt(),
      questionCount: (json['questionCount'] as num?)?.toInt() ?? 0,
      totalPoints: (json['totalPoints'] as num?)?.toInt() ?? 0,
      attemptsUsed: (json['attemptsUsed'] as num?)?.toInt() ?? 0,
      bestPercent: (json['bestPercent'] as num?)?.toInt(),
      passed: json['passed'] == true,
    );
  }
}

class QuizQuestionItem {
  const QuizQuestionItem({
    required this.id,
    required this.text,
    required this.options,
    required this.points,
    required this.isMultiple,
    this.correct,
    this.explanation,
  });

  final String id;
  final String text;
  final List<String> options;
  final int points;
  final bool isMultiple;
  final List<int>? correct;
  final String? explanation;

  factory QuizQuestionItem.fromJson(Map<String, dynamic> json) {
    return QuizQuestionItem(
      id: json['id'] as String,
      text: json['text'] as String? ?? '',
      options: ((json['options'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      points: (json['points'] as num?)?.toInt() ?? 1,
      isMultiple: json['isMultiple'] == true,
      correct: (json['correct'] as List?)
          ?.map((e) => (e as num).toInt())
          .toList(),
      explanation: json['explanation'] as String?,
    );
  }
}

/// Active or submitted quiz attempt from `POST /quizzes/{id}/attempts`,
/// `GET /attempts/{id}`, and `POST /attempts/{id}/submit`.
class QuizAttemptDetail {
  const QuizAttemptDetail({
    required this.id,
    required this.quizId,
    required this.status,
    required this.startedAt,
    required this.serverTime,
    required this.totalPoints,
    required this.answers,
    required this.questions,
    this.expiresAt,
    this.submittedAt,
    this.score,
    this.percent,
    this.passed,
  });

  final String id;
  final String quizId;
  final String status; // in_progress | submitted
  final DateTime startedAt;
  final DateTime? expiresAt;
  final DateTime? submittedAt;
  final DateTime serverTime;
  final int? score;
  final int totalPoints;
  final int? percent;
  final bool? passed;
  final Map<String, List<int>> answers;
  final List<QuizQuestionItem> questions;

  bool get isSubmitted => status == 'submitted';

  factory QuizAttemptDetail.fromJson(Map<String, dynamic> json) {
    final answersMap = <String, List<int>>{};
    final rawAnswers = (json['answers'] as List?) ?? const [];
    for (final item in rawAnswers) {
      if (item is Map<String, dynamic>) {
        final qid = item['questionId'] as String?;
        final selected = (item['selected'] as List?)
                ?.map((e) => (e as num).toInt())
                .toList() ??
            const <int>[];
        if (qid != null) {
          answersMap[qid] = selected;
        }
      }
    }

    final questions = ((json['questions'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(QuizQuestionItem.fromJson)
        .toList();

    return QuizAttemptDetail(
      id: json['id'] as String,
      quizId: json['quizId'] as String,
      status: json['status'] as String? ?? 'in_progress',
      startedAt: DateTime.tryParse(json['startedAt']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      expiresAt: json['expiresAt'] != null
          ? DateTime.tryParse(json['expiresAt'].toString())
          : null,
      submittedAt: json['submittedAt'] != null
          ? DateTime.tryParse(json['submittedAt'].toString())
          : null,
      serverTime: DateTime.tryParse(json['serverTime']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      score: (json['score'] as num?)?.toInt(),
      totalPoints: (json['totalPoints'] as num?)?.toInt() ?? 0,
      percent: (json['percent'] as num?)?.toInt(),
      passed: json['passed'] as bool?,
      answers: answersMap,
      questions: questions,
    );
  }
}
