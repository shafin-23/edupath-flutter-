import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/network/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../data/quiz_models.dart';
import '../data/quiz_repository.dart';

enum _SaveStatus { idle, saving, saved, savedLocally }

/// Exam-taking screen built for flaky networks:
/// - Automatically resumes any running attempt on entry
/// - Auto-saves every answer change locally + remotely via `PUT /attempts/{id}/answers`
/// - Uses server clock delta for accurate countdowns regardless of device clock skew
class QuizScreen extends ConsumerStatefulWidget {
  const QuizScreen({
    super.key,
    required this.courseId,
    required this.quizId,
    this.quizTitle,
  });

  final String courseId;
  final String quizId;
  final String? quizTitle;

  @override
  ConsumerState<QuizScreen> createState() => _QuizScreenState();
}

class _QuizScreenState extends ConsumerState<QuizScreen> {
  QuizAttemptDetail? _attempt;
  Map<String, List<int>> _answers = {};
  int _currentIndex = 0;

  bool _loading = true;
  bool _submitting = false;
  String? _error;
  bool _restoredDraftNotice = false;
  _SaveStatus _saveStatus = _SaveStatus.idle;

  Timer? _countdownTimer;
  Timer? _saveDebounce;
  Duration? _remaining;
  Duration _serverClockOffset = Duration.zero;

  @override
  void initState() {
    super.initState();
    Future.microtask(_startOrResume);
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _saveDebounce?.cancel();
    super.dispose();
  }

  Future<void> _startOrResume() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    try {
      final result = await ref
          .read(quizRepositoryProvider)
          .startOrResumeAttempt(widget.quizId);

      if (!mounted) return;
      final attempt = result.attempt;
      _serverClockOffset =
          attempt.serverTime.difference(DateTime.now().toUtc());

      setState(() {
        _attempt = attempt;
        _answers = Map<String, List<int>>.from(
          attempt.answers.map((k, v) => MapEntry(k, List<int>.from(v))),
        );
        _restoredDraftNotice = result.restoredLocalDraft;
        _loading = false;
      });

      if (!attempt.isSubmitted && attempt.expiresAt != null) {
        _startCountdown(attempt.expiresAt!);
      }
      if (result.restoredLocalDraft) {
        _flushAnswersNow();
      }
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.userMessage;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'Quizzes require an internet connection to start or resume.';
        });
      }
    }
  }

  void _startCountdown(DateTime expiresAt) {
    _countdownTimer?.cancel();
    void update() {
      final nowServer = DateTime.now().toUtc().add(_serverClockOffset);
      final diff = expiresAt.difference(nowServer);
      if (!mounted) return;
      if (diff.isNegative || diff.inSeconds <= 0) {
        _countdownTimer?.cancel();
        setState(() => _remaining = Duration.zero);
        if (!_submitting && _attempt?.isSubmitted == false) {
          _submitQuiz(autoTriggered: true);
        }
      } else {
        setState(() => _remaining = diff);
      }
    }

    update();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) => update());
  }

  void _selectOption(QuizQuestionItem question, int optionIndex) {
    if (_attempt == null || _attempt!.isSubmitted) return;

    final current = List<int>.from(_answers[question.id] ?? const <int>[]);
    if (question.isMultiple) {
      if (current.contains(optionIndex)) {
        current.remove(optionIndex);
      } else {
        current.add(optionIndex);
      }
    } else {
      current
        ..clear()
        ..add(optionIndex);
    }

    setState(() {
      _answers[question.id] = current;
      _saveStatus = _SaveStatus.saving;
    });

    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 500), _flushAnswersNow);
  }

  Future<void> _flushAnswersNow() async {
    final attempt = _attempt;
    if (attempt == null || attempt.isSubmitted) return;

    try {
      final synced = await ref.read(quizRepositoryProvider).saveAnswersDraft(
            attemptId: attempt.id,
            quizId: attempt.quizId,
            answers: _answers,
          );
      if (!mounted) return;
      setState(() {
        _saveStatus =
            synced ? _SaveStatus.saved : _SaveStatus.savedLocally;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.isAttemptClosed) {
        await _submitQuiz(autoTriggered: true);
      } else {
        setState(() => _saveStatus = _SaveStatus.savedLocally);
      }
    }
  }

  Future<void> _submitQuiz({bool autoTriggered = false}) async {
    final attempt = _attempt;
    if (attempt == null || _submitting) return;

    if (!autoTriggered) {
      final unanswered = attempt.questions
          .where((q) => (_answers[q.id]?.isEmpty ?? true))
          .length;

      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Submit quiz?'),
          content: Text(
            unanswered > 0
                ? 'You still have $unanswered unanswered question(s). Submit anyway?'
                : 'Ready to submit your answers for grading?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Review'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Submit'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }

    setState(() => _submitting = true);
    _saveDebounce?.cancel();

    try {
      final graded = await ref.read(quizRepositoryProvider).submitAttempt(
            attemptId: attempt.id,
            answers: _answers,
          );
      _countdownTimer?.cancel();
      ref.invalidate(courseQuizzesProvider(widget.courseId));

      if (!mounted) return;
      setState(() {
        _attempt = graded;
        _submitting = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _submitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.isNetworkError
                ? 'Your answers are safely saved locally. Reconnect and tap Submit again.'
                : e.userMessage,
          ),
        ),
      );
    }
  }

  String _formatCountdown(Duration d) {
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.quizTitle ?? 'Quiz'),
        actions: [
          if (_remaining != null && _attempt?.isSubmitted == false)
            Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: _remaining!.inSeconds < 60
                        ? AppTheme.danger.withValues(alpha: 0.12)
                        : AppTheme.primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.timer_outlined,
                        size: 15,
                        color: _remaining!.inSeconds < 60
                            ? AppTheme.danger
                            : AppTheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _formatCountdown(_remaining!),
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: _remaining!.inSeconds < 60
                              ? AppTheme.danger
                              : AppTheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? ErrorStateView(
                        message: _error!,
                        onRetry: _startOrResume,
                      )
                    : _attempt == null
                        ? const SizedBox.shrink()
                        : _attempt!.isSubmitted
                            ? _buildResultView(_attempt!)
                            : _buildTakingView(_attempt!),
          ),
        ],
      ),
    );
  }

  Widget _buildTakingView(QuizAttemptDetail attempt) {
    if (attempt.questions.isEmpty) {
      return const EmptyStateView(
        icon: Icons.quiz_outlined,
        title: 'No questions available',
        subtitle: 'This quiz does not contain any questions yet.',
      );
    }

    final question = attempt.questions[_currentIndex];
    final selected = _answers[question.id] ?? const <int>[];

    return Column(
      children: [
        if (_restoredDraftNotice)
          Container(
            width: double.infinity,
            color: const Color(0xFFECFDF5),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            child: const Text(
              'Recovered your saved answers from before the interruption.',
              style: TextStyle(
                color: AppTheme.secondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Row(
            children: [
              Text(
                'Question ${_currentIndex + 1} of ${attempt.questions.length}',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textPrimary,
                ),
              ),
              const Spacer(),
              _SaveIndicator(status: _saveStatus),
            ],
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: attempt.questions.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, index) {
              final q = attempt.questions[index];
              final answered = _answers[q.id]?.isNotEmpty ?? false;
              final active = index == _currentIndex;
              return InkWell(
                onTap: () => setState(() => _currentIndex = index),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: active
                        ? AppTheme.primary
                        : answered
                            ? AppTheme.secondary.withValues(alpha: 0.14)
                            : Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: active
                          ? AppTheme.primary
                          : answered
                              ? AppTheme.secondary
                              : AppTheme.border,
                    ),
                  ),
                  child: Text(
                    '${index + 1}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: active
                          ? Colors.white
                          : answered
                              ? AppTheme.secondary
                              : AppTheme.textSecondary,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            question.isMultiple
                                ? 'Select all that apply'
                                : 'Select one answer',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.secondary,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '${question.points} pt${question.points == 1 ? '' : 's'}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        question.text,
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              for (var i = 0; i < question.options.length; i++) ...[
                _OptionTile(
                  label: question.options[i],
                  isSelected: selected.contains(i),
                  isMultiple: question.isMultiple,
                  onTap: () => _selectOption(question, i),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: AppTheme.border)),
            ),
            child: Row(
              children: [
                if (_currentIndex > 0)
                  OutlinedButton(
                    onPressed: () => setState(() => _currentIndex--),
                    child: const Text('Previous'),
                  ),
                const Spacer(),
                if (_currentIndex < attempt.questions.length - 1)
                  FilledButton(
                    onPressed: () => setState(() => _currentIndex++),
                    child: const Text('Next question'),
                  )
                else
                  FilledButton(
                    onPressed: _submitting ? null : _submitQuiz,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.secondary,
                    ),
                    child: _submitting
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Submit quiz'),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildResultView(QuizAttemptDetail attempt) {
    final passed = attempt.passed == true;
    final percent = attempt.percent ?? 0;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: passed ? AppTheme.secondary : AppTheme.primary,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              Icon(
                passed ? Icons.emoji_events_rounded : Icons.assignment_turned_in_rounded,
                color: Colors.white,
                size: 40,
              ),
              const SizedBox(height: 10),
              Text(
                '$percent%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 34,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                passed
                    ? 'Passed • ${attempt.score ?? 0} / ${attempt.totalPoints} points'
                    : 'Submitted • ${attempt.score ?? 0} / ${attempt.totalPoints} points',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.9),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'Answer Breakdown',
          style: TextStyle(
            fontSize: 16.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 10),
        for (var i = 0; i < attempt.questions.length; i++) ...[
          _GradedQuestionCard(
            index: i,
            question: attempt.questions[i],
            selected: attempt.answers[attempt.questions[i].id] ?? const [],
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }
}

class _SaveIndicator extends StatelessWidget {
  const _SaveIndicator({required this.status});

  final _SaveStatus status;

  @override
  Widget build(BuildContext context) {
    final (IconData icon, String label, Color color) = switch (status) {
      _SaveStatus.idle => (
          Icons.shield_outlined,
          'Auto-save on',
          AppTheme.textSecondary,
        ),
      _SaveStatus.saving => (
          Icons.sync_rounded,
          'Saving...',
          AppTheme.primary,
        ),
      _SaveStatus.saved => (
          Icons.cloud_done_outlined,
          'Saved',
          AppTheme.secondary,
        ),
      _SaveStatus.savedLocally => (
          Icons.save_outlined,
          'Saved locally',
          AppTheme.warning,
        ),
    };

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _OptionTile extends StatelessWidget {
  const _OptionTile({
    required this.label,
    required this.isSelected,
    required this.isMultiple,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final bool isMultiple;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: isSelected
              ? AppTheme.primary.withValues(alpha: 0.08)
              : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? AppTheme.primary : AppTheme.border,
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            Icon(
              isMultiple
                  ? (isSelected
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded)
                  : (isSelected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_off_rounded),
              color: isSelected ? AppTheme.primary : AppTheme.textSecondary,
              size: 22,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  color: AppTheme.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GradedQuestionCard extends StatelessWidget {
  const _GradedQuestionCard({
    required this.index,
    required this.question,
    required this.selected,
  });

  final int index;
  final QuizQuestionItem question;
  final List<int> selected;

  @override
  Widget build(BuildContext context) {
    final correctSet = (question.correct ?? const <int>[]).toSet();
    final selectedSet = selected.toSet();
    final isCorrect =
        correctSet.isNotEmpty &&
        correctSet.length == selectedSet.length &&
        correctSet.containsAll(selectedSet);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'Q${index + 1}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  isCorrect ? Icons.check_circle_rounded : Icons.cancel_rounded,
                  size: 18,
                  color: isCorrect ? AppTheme.success : AppTheme.danger,
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              question.text,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            for (var i = 0; i < question.options.length; i++)
              if (selectedSet.contains(i) || correctSet.contains(i))
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '${correctSet.contains(i) ? '✓' : '✗'} ${question.options[i]}',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: correctSet.contains(i)
                          ? AppTheme.success
                          : AppTheme.danger,
                    ),
                  ),
                ),
            if (question.explanation != null &&
                question.explanation!.isNotEmpty) ...[
              const Divider(height: 16),
              Text(
                question.explanation!,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondary,
                  height: 1.4,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
