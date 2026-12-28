import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';

import '../../../core/config/app_config.dart';
import '../../../core/media/file_support.dart';
import '../../../core/network/api_error.dart';
import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/connectivity_banner.dart';
import '../../../core/widgets/state_views.dart';
import '../data/lesson_models.dart';
import 'lesson_providers.dart';
import 'widgets/lesson_notes_sheet.dart';

/// Interruption-resilient lesson player supporting:
/// - local downloaded files (zero buffering offline)
/// - adaptive HLS streaming for unstable connections
/// - automatic resume from the exact saved second
/// - silent recovery when signed playback URLs expire (`MEDIA_URL_EXPIRED`)
/// - periodic + lifecycle-triggered progress saves to the offline sync queue
class LessonPlayerScreen extends ConsumerStatefulWidget {
  const LessonPlayerScreen({
    super.key,
    required this.courseId,
    required this.lessonId,
  });

  final String courseId;
  final String lessonId;

  @override
  ConsumerState<LessonPlayerScreen> createState() => _LessonPlayerScreenState();
}

class _LessonPlayerScreenState extends ConsumerState<LessonPlayerScreen>
    with WidgetsBindingObserver {
  VideoPlayerController? _controller;
  PlaybackInfo? _playbackInfo;
  Timer? _persistTimer;

  bool _initializingPlayer = false;
  bool _playingOfflineFile = false;
  bool _recoveringExpiredUrl = false;
  String? _playerError;
  double _playbackSpeed = 1.0;
  int _lastPersistedSecond = -1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future.microtask(_bootstrapLesson);
  }

  @override
  void didUpdateWidget(covariant LessonPlayerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lessonId != widget.lessonId) {
      _persistProgressNow();
      _teardownPlayer();
      _lastPersistedSecond = -1;
      Future.microtask(_bootstrapLesson);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Save playback position immediately whenever a call or background switch
    // interrupts the student's study session.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _controller?.pause();
      _persistProgressNow();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _persistProgressNow();
    _teardownPlayer();
    super.dispose();
  }

  Future<void> _bootstrapLesson() async {
    final repo = ref.read(lessonRepositoryProvider);
    var lesson = await repo.getLessonById(widget.lessonId);

    if (lesson == null) {
      try {
        await repo.refreshLesson(widget.lessonId);
        lesson = await repo.getLessonById(widget.lessonId);
      } catch (_) {}
    }

    if (!mounted || lesson == null) return;

    if (lesson.isPlayableMedia) {
      await _initializeMediaPlayer(lesson);
    }
  }

  Future<void> _initializeMediaPlayer(
    LessonItem lesson, {
    int? forceResumeSeconds,
  }) async {
    setState(() {
      _initializingPlayer = true;
      _playerError = null;
    });

    await _teardownPlayer();

    try {
      VideoPlayerController controller;
      var resumeSeconds = forceResumeSeconds ?? lesson.positionSeconds;

      if (lesson.isDownloaded) {
        _playingOfflineFile = true;
        controller = createLocalVideoController(lesson.localMediaPath!);
      } else {
        _playingOfflineFile = false;
        final playback = await ref
            .read(lessonRepositoryProvider)
            .fetchPlaybackInfo(lesson.id);
        _playbackInfo = playback;

        // Resume from whichever timestamp is further along between local and server.
        if (forceResumeSeconds == null &&
            playback.resumeAtSeconds > resumeSeconds) {
          resumeSeconds = playback.resumeAtSeconds;
        }

        controller = VideoPlayerController.networkUrl(
          Uri.parse(playback.preferredStreamUrl),
        );
      }

      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }

      final durationSecs = controller.value.duration.inSeconds;
      if (resumeSeconds > 2 &&
          (durationSecs == 0 || resumeSeconds < durationSecs - 3)) {
        await controller.seekTo(Duration(seconds: resumeSeconds));
      }

      controller.addListener(_onPlayerTick);
      await controller.setPlaybackSpeed(_playbackSpeed);

      _controller = controller;
      _startPersistTimer();

      setState(() {
        _initializingPlayer = false;
      });
    } on ApiException catch (e) {
      if (mounted) {
        setState(() {
          _initializingPlayer = false;
          _playerError = e.userMessage;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _initializingPlayer = false;
          _playerError = _playingOfflineFile
              ? 'Could not open the downloaded file. Try re-downloading this lesson.'
              : 'Video playback could not start on this connection. You can retry or download this lesson for offline study.';
        });
      }
    }
  }

  void _onPlayerTick() {
    final controller = _controller;
    if (controller == null || !mounted) return;

    // Detect signed URL expiry mid-stream and refresh seamlessly at the exact second.
    if (controller.value.hasError &&
        !_playingOfflineFile &&
        !_recoveringExpiredUrl &&
        (_playbackInfo?.isNearExpiry ?? false)) {
      _recoverExpiredPlaybackUrl();
    }
  }

  Future<void> _recoverExpiredPlaybackUrl() async {
    _recoveringExpiredUrl = true;
    final currentSecond = _controller?.value.position.inSeconds ?? 0;
    final lesson =
        await ref.read(lessonRepositoryProvider).getLessonById(widget.lessonId);
    if (lesson != null && mounted) {
      await _initializeMediaPlayer(lesson, forceResumeSeconds: currentSecond);
      await _controller?.play();
    }
    _recoveringExpiredUrl = false;
  }

  void _startPersistTimer() {
    _persistTimer?.cancel();
    _persistTimer = Timer.periodic(AppConfig.playbackPersistInterval, (_) {
      if (_controller?.value.isPlaying == true) {
        // Save locally every 5s for crash safety, and batch network pushes
        // every 15s during continuous playback to go easy on flaky networks.
        _persistProgressNow(
          syncDelay: const Duration(seconds: 15),
        );
      }
    });
  }

  Future<void> _persistProgressNow({
    bool? markCompleted,
    Duration syncDelay = const Duration(milliseconds: 900),
  }) async {
    final controller = _controller;
    final currentSec = controller?.value.position.inSeconds ?? 0;
    final totalSec = controller?.value.duration.inSeconds ?? 0;

    final autoCompleted =
        totalSec > 0 && (currentSec / totalSec) >= 0.90;
    final completed = markCompleted ?? autoCompleted;

    if (!completed &&
        markCompleted == null &&
        (currentSec <= 0 || currentSec == _lastPersistedSecond)) {
      return;
    }

    _lastPersistedSecond = currentSec;

    await ref.read(lessonRepositoryProvider).saveProgress(
          lessonId: widget.lessonId,
          positionSeconds: currentSec,
          completed: completed,
        );
    ref.read(syncControllerProvider.notifier).scheduleSync(delay: syncDelay);
  }

  Future<void> _teardownPlayer() async {
    _persistTimer?.cancel();
    _persistTimer = null;
    final old = _controller;
    _controller = null;
    if (old != null) {
      old.removeListener(_onPlayerTick);
      await old.dispose();
    }
  }

  Future<void> _downloadLesson(LessonItem lesson) async {
    try {
      await ref.read(lessonRepositoryProvider).downloadLesson(lesson);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Saved for offline study.'),
        ),
      );
      if (lesson.isPlayableMedia && !_playingOfflineFile) {
        final refreshed =
            await ref.read(lessonRepositoryProvider).getLessonById(lesson.id);
        if (refreshed != null && mounted) {
          final currentSec = _controller?.value.position.inSeconds ?? 0;
          await _initializeMediaPlayer(
            refreshed,
            forceResumeSeconds: currentSec,
          );
        }
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.userMessage)),
      );
    }
  }

  Future<void> _openPdf(LessonItem lesson) async {
    try {
      final playback = await ref
          .read(lessonRepositoryProvider)
          .fetchPlaybackInfo(lesson.id);
      final uri = Uri.tryParse(playback.url);
      if (uri != null) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.userMessage)),
      );
    }
  }

  String _formatTime(Duration d) {
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final lessonAsync = ref.watch(lessonDetailProvider(widget.lessonId));
    final allLessonsAsync = ref.watch(courseLessonsProvider(widget.courseId));
    final downloadMap = ref.watch(downloadProgressProvider).value ?? const {};
    final downloadProgress = downloadMap[widget.lessonId];

    return Scaffold(
      appBar: AppBar(
        title: Text(lessonAsync.value?.title ?? 'Lesson'),
        actions: [
          if (lessonAsync.value case final lesson? when lesson.hasMedia)
            if (downloadProgress != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      value: downloadProgress,
                      strokeWidth: 2.5,
                    ),
                  ),
                ),
              )
            else if (lesson.isDownloaded)
              IconButton(
                tooltip: 'Remove offline copy',
                icon: const Icon(
                  Icons.offline_pin_rounded,
                  color: AppTheme.secondary,
                ),
                onPressed: () async {
                  await ref
                      .read(lessonRepositoryProvider)
                      .removeDownload(lesson.id);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Offline copy removed.')),
                  );
                },
              )
            else
              IconButton(
                tooltip: 'Download for offline study',
                icon: const Icon(Icons.download_for_offline_outlined),
                onPressed: () => _downloadLesson(lesson),
              ),
        ],
      ),
      body: Column(
        children: [
          const ConnectivityBanner(),
          Expanded(
            child: lessonAsync.when(
              // Keep the mounted video player alive while local progress saves
              // or background syncs reload the lesson row from storage.
              skipLoadingOnReload: true,
              skipLoadingOnRefresh: true,
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => ErrorStateView(
                message: err.toString(),
                onRetry: _bootstrapLesson,
              ),
              data: (lesson) {
                if (lesson == null) {
                  return ErrorStateView(
                    message: 'Lesson details are not cached yet.',
                    onRetry: _bootstrapLesson,
                  );
                }

                final siblings = allLessonsAsync.value ?? const <LessonItem>[];
                final idx = siblings.indexWhere((l) => l.id == lesson.id);
                final prevLesson = idx > 0 ? siblings[idx - 1] : null;
                final nextLesson = (idx >= 0 && idx < siblings.length - 1)
                    ? siblings[idx + 1]
                    : null;

                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
                  children: [
                    if (lesson.isPlayableMedia)
                      _buildMediaPlayerCard(lesson)
                    else if (lesson.type == 'article')
                      _buildArticleCard(lesson)
                    else
                      _buildPdfCard(lesson),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                lesson.title,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textPrimary,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _playingOfflineFile
                                    ? 'Playing from device storage (Offline)'
                                    : (_playbackInfo?.isUsingHls == true
                                        ? 'Adaptive HLS stream (auto-adjusts to network speed)'
                                        : 'Lesson ${lesson.position + 1} • ${lesson.type.toUpperCase()}'),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: _playingOfflineFile
                                      ? AppTheme.secondary
                                      : AppTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () async {
                              await _persistProgressNow(
                                markCompleted: !lesson.isCompleted,
                              );
                            },
                            style: FilledButton.styleFrom(
                              backgroundColor: lesson.isCompleted
                                  ? AppTheme.secondary
                                  : AppTheme.primary,
                            ),
                            icon: Icon(
                              lesson.isCompleted
                                  ? Icons.check_circle_rounded
                                  : Icons.check_circle_outline_rounded,
                              size: 19,
                            ),
                            label: Text(
                              lesson.isCompleted
                                  ? 'Completed'
                                  : 'Mark as complete',
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (prevLesson != null || nextLesson != null) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (prevLesson != null)
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () => context.pushReplacement(
                                  '/courses/${widget.courseId}/lessons/${prevLesson.id}',
                                ),
                                icon: const Icon(
                                  Icons.chevron_left_rounded,
                                  size: 19,
                                ),
                                label: const Text('Previous'),
                              ),
                            ),
                          if (prevLesson != null && nextLesson != null)
                            const SizedBox(width: 10),
                          if (nextLesson != null)
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: nextLesson.isLocked
                                    ? null
                                    : () => context.pushReplacement(
                                          '/courses/${widget.courseId}/lessons/${nextLesson.id}',
                                        ),
                                icon: const Icon(
                                  Icons.chevron_right_rounded,
                                  size: 19,
                                ),
                                label: const Text('Next lesson'),
                              ),
                            ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 24),
                    LessonNotesSection(
                      lessonId: lesson.id,
                      currentPlaybackSeconds: () =>
                          _controller?.value.position.inSeconds ??
                          lesson.positionSeconds,
                      onSeekToTimestamp: lesson.isPlayableMedia
                          ? (sec) async {
                              await _controller
                                  ?.seekTo(Duration(seconds: sec));
                              await _controller?.play();
                            }
                          : null,
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMediaPlayerCard(LessonItem lesson) {
    if (_initializingPlayer) {
      return Container(
        height: 210,
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(14),
        ),
        child: const Center(
          child: CircularProgressIndicator(color: Colors.white),
        ),
      );
    }

    if (_playerError != null || _controller == null) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          children: [
            const Icon(
              Icons.signal_wifi_connected_no_internet_4_rounded,
              color: Colors.white70,
              size: 36,
            ),
            const SizedBox(height: 10),
            Text(
              _playerError ?? 'Unable to load media right now.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 13.5),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              children: [
                FilledButton.icon(
                  onPressed: () => _initializeMediaPlayer(lesson),
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: AppTheme.primary,
                  ),
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: const Text('Retry'),
                ),
                if (lesson.hasMedia && !lesson.isDownloaded)
                  OutlinedButton.icon(
                    onPressed: () => _downloadLesson(lesson),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Colors.white38),
                    ),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Download'),
                  ),
              ],
            ),
          ],
        ),
      );
    }

    final controller = _controller!;

    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: Container(
        color: const Color(0xFF0F172A),
        child: ValueListenableBuilder<VideoPlayerValue>(
          valueListenable: controller,
          // Keep the VideoPlayer platform view stable across scrubber updates.
          child: VideoPlayer(
            controller,
            key: ValueKey(widget.lessonId),
          ),
          builder: (context, value, videoChild) {
            final duration = value.duration;
            final position = value.position;
            final maxMs = duration.inMilliseconds.toDouble();
            final posMs = position.inMilliseconds
                .toDouble()
                .clamp(0.0, maxMs > 0 ? maxMs : 1.0);

            return Column(
              children: [
                AspectRatio(
                  aspectRatio:
                      value.aspectRatio > 0 ? value.aspectRatio : 16 / 9,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      videoChild!,
                      if (value.isBuffering)
                        const CircularProgressIndicator(color: Colors.white),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
                  child: Column(
                    children: [
                      SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                        ),
                        child: Slider(
                          value: maxMs > 0 ? posMs : 0,
                          max: maxMs > 0 ? maxMs : 1,
                          activeColor: const Color(0xFF5EEAD4),
                          inactiveColor: Colors.white24,
                          onChanged: (ms) {
                            controller.seekTo(
                              Duration(milliseconds: ms.round()),
                            );
                          },
                          onChangeEnd: (_) => _persistProgressNow(),
                        ),
                      ),
                      Row(
                        children: [
                          Text(
                            '${_formatTime(position)} / ${_formatTime(duration)}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            tooltip: 'Back 10s',
                            onPressed: () {
                              final target =
                                  position - const Duration(seconds: 10);
                              controller.seekTo(
                                target.isNegative ? Duration.zero : target,
                              );
                              _persistProgressNow();
                            },
                            icon: const Icon(
                              Icons.replay_10_rounded,
                              color: Colors.white,
                            ),
                          ),
                          IconButton(
                            tooltip: value.isPlaying ? 'Pause' : 'Play',
                            onPressed: () {
                              if (value.isPlaying) {
                                controller.pause();
                                _persistProgressNow();
                              } else {
                                controller.play();
                              }
                            },
                            icon: Icon(
                              value.isPlaying
                                  ? Icons.pause_circle_filled_rounded
                                  : Icons.play_circle_fill_rounded,
                              color: Colors.white,
                              size: 34,
                            ),
                          ),
                          IconButton(
                            tooltip: 'Forward 10s',
                            onPressed: () {
                              final target =
                                  position + const Duration(seconds: 10);
                              controller.seekTo(
                                target > duration ? duration : target,
                              );
                              _persistProgressNow();
                            },
                            icon: const Icon(
                              Icons.forward_10_rounded,
                              color: Colors.white,
                            ),
                          ),
                          PopupMenuButton<double>(
                            tooltip: 'Playback speed',
                            initialValue: _playbackSpeed,
                            onSelected: (speed) async {
                              setState(() => _playbackSpeed = speed);
                              await controller.setPlaybackSpeed(speed);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(value: 0.75, child: Text('0.75x')),
                              PopupMenuItem(value: 1.0, child: Text('1.0x')),
                              PopupMenuItem(value: 1.25, child: Text('1.25x')),
                              PopupMenuItem(value: 1.5, child: Text('1.5x')),
                              PopupMenuItem(value: 2.0, child: Text('2.0x')),
                            ],
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 6),
                              child: Text(
                                '${_playbackSpeed}x',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildArticleCard(LessonItem lesson) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.article_outlined, color: AppTheme.primary, size: 18),
                SizedBox(width: 6),
                Text(
                  'Reading Material (Available Offline)',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.secondary,
                  ),
                ),
              ],
            ),
            const Divider(height: 22),
            Text(
              (lesson.content != null && lesson.content!.trim().isNotEmpty)
                  ? lesson.content!
                  : 'No article body available for this lesson.',
              style: const TextStyle(
                fontSize: 15,
                height: 1.65,
                color: AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPdfCard(LessonItem lesson) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            const Icon(
              Icons.picture_as_pdf_rounded,
              size: 44,
              color: AppTheme.primary,
            ),
            const SizedBox(height: 10),
            Text(
              lesson.isDownloaded
                  ? 'PDF saved on your device'
                  : 'PDF Study Guide',
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              lesson.isDownloaded
                  ? 'Stored locally at ${lesson.localMediaPath}'
                  : 'Open online or download so you can read without internet.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppTheme.textSecondary,
              ),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              children: [
                FilledButton.icon(
                  onPressed: () => _openPdf(lesson),
                  icon: const Icon(Icons.open_in_new_rounded, size: 18),
                  label: const Text('Open PDF'),
                ),
                if (lesson.hasMedia && !lesson.isDownloaded)
                  OutlinedButton.icon(
                    onPressed: () => _downloadLesson(lesson),
                    icon: const Icon(Icons.download_rounded, size: 18),
                    label: const Text('Download offline'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
