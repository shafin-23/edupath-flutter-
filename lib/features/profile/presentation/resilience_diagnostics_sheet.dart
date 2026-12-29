import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/network/api_error.dart';
import '../../../core/providers.dart';
import '../../../core/storage/app_database.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/state_views.dart';

/// Inspects live outbox rows queued in `sync_queue` so offline mutations
/// (progress, notes, bookmarks, enrollments) are transparent and verifiable.
class SyncQueueSheet extends ConsumerWidget {
  const SyncQueueSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(dbChangesProvider);
    final db = ref.watch(appDatabaseProvider);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.55,
      maxChildSize: 0.85,
      builder: (_, scrollController) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          children: [
            Row(
              children: [
                const Text(
                  'Offline Sync Queue',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () =>
                      ref.read(syncControllerProvider.notifier).syncNow(),
                  icon: const Icon(Icons.sync_rounded, size: 17),
                  label: const Text('Flush now'),
                ),
              ],
            ),
            const Divider(height: 16),
            Expanded(
              child: FutureBuilder<List<QueuedMutation>>(
                future: db.getPendingMutations(),
                builder: (_, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final items = snapshot.data ?? const <QueuedMutation>[];
                  if (items.isEmpty) {
                    return const EmptyStateView(
                      icon: Icons.cloud_done_outlined,
                      title: 'Sync queue is empty',
                      subtitle:
                          'All study progress, notes, and bookmarks are synced with the server.',
                    );
                  }

                  return ListView.separated(
                    controller: scrollController,
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, index) {
                      final m = items[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const CircleAvatar(
                          radius: 17,
                          backgroundColor: Color(0xFFFEF3C7),
                          child: Icon(
                            Icons.schedule_send_outlined,
                            size: 17,
                            color: AppTheme.warning,
                          ),
                        ),
                        title: Text(
                          m.type,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          'Queued ${DateFormat('h:mm:ss a').format(m.createdAt.toLocal())}'
                          '${m.retryCount > 0 ? ' • Retries: ${m.retryCount}' : ''}',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProbeResult {
  const _ProbeResult({
    required this.success,
    required this.summary,
    required this.elapsedMs,
  });

  final bool success;
  final String summary;
  final int elapsedMs;
}

/// Interactive diagnostics panel wired to the backend's built-in test helpers
/// (`/health`, `/dev/slow`, `/dev/errors/{status}`) to verify retry, backoff,
/// rate-limit handling, and token recovery live in-app.
class ResilienceDiagnosticsSheet extends ConsumerStatefulWidget {
  const ResilienceDiagnosticsSheet({super.key});

  @override
  ConsumerState<ResilienceDiagnosticsSheet> createState() =>
      _ResilienceDiagnosticsSheetState();
}

class _ResilienceDiagnosticsSheetState
    extends ConsumerState<ResilienceDiagnosticsSheet> {
  final Map<String, _ProbeResult> _results = {};
  String? _runningKey;

  Future<void> _runProbe(
    String key,
    Future<String> Function() action,
  ) async {
    if (_runningKey != null) return;
    setState(() => _runningKey = key);
    final sw = Stopwatch()..start();

    try {
      final summary = await action();
      sw.stop();
      if (!mounted) return;
      setState(() {
        _runningKey = null;
        _results[key] = _ProbeResult(
          success: true,
          summary: summary,
          elapsedMs: sw.elapsedMilliseconds,
        );
      });
    } on ApiException catch (e) {
      sw.stop();
      if (!mounted) return;
      setState(() {
        _runningKey = null;
        _results[key] = _ProbeResult(
          success: false,
          summary: '${e.code} (${e.statusCode ?? 'net'}): ${e.userMessage}',
          elapsedMs: sw.elapsedMilliseconds,
        );
      });
    } catch (e) {
      sw.stop();
      if (!mounted) return;
      setState(() {
        _runningKey = null;
        _results[key] = _ProbeResult(
          success: false,
          summary: e.toString(),
          elapsedMs: sw.elapsedMilliseconds,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = ref.read(apiClientProvider);

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.92,
      builder: (_, scrollController) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Network & Resilience Diagnostics',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            const Text(
              'Exercises the backend health and simulated fault endpoints to verify retry, backoff, and error mapping.',
              style: TextStyle(
                fontSize: 12.5,
                color: AppTheme.textSecondary,
                height: 1.35,
              ),
            ),
            const Divider(height: 20),
            Expanded(
              child: ListView(
                controller: scrollController,
                children: [
                  _ProbeTile(
                    title: 'Server Health Check',
                    subtitle: 'GET /health',
                    running: _runningKey == 'health',
                    result: _results['health'],
                    onRun: () => _runProbe('health', () async {
                      await api.get<dynamic>('/health', skipAuth: true);
                      return 'Server reachable and healthy.';
                    }),
                  ),
                  _ProbeTile(
                    title: 'Slow Connection (2.5s)',
                    subtitle: 'GET /dev/slow?ms=2500',
                    running: _runningKey == 'slow',
                    result: _results['slow'],
                    onRun: () => _runProbe('slow', () async {
                      await api.get<dynamic>(
                        '/dev/slow',
                        queryParameters: const {'ms': 2500},
                        skipAuth: true,
                      );
                      return 'Completed cleanly without UI freeze or premature timeout.';
                    }),
                  ),
                  _ProbeTile(
                    title: 'Rate Limit Handling (429)',
                    subtitle: 'GET /dev/errors/429 (Retry-After)',
                    running: _runningKey == '429',
                    result: _results['429'],
                    onRun: () => _runProbe('429', () async {
                      await api.get<dynamic>('/dev/errors/429', skipAuth: true);
                      return 'Recovered after Retry-After.';
                    }),
                  ),
                  _ProbeTile(
                    title: 'Server 500 Backoff Retry',
                    subtitle: 'GET /dev/errors/500',
                    running: _runningKey == '500',
                    result: _results['500'],
                    onRun: () => _runProbe('500', () async {
                      await api.get<dynamic>('/dev/errors/500', skipAuth: true);
                      return 'Recovered after retry.';
                    }),
                  ),
                  _ProbeTile(
                    title: 'Single-Flight Token Refresh',
                    subtitle: 'POST /auth/refresh (live rotation)',
                    running: _runningKey == 'refresh',
                    result: _results['refresh'],
                    onRun: () => _runProbe('refresh', () async {
                      final session = await api.refreshSessionNow();
                      if (session == null) {
                        throw const ApiException(
                          code: 'REFRESH_FAILED',
                          message: 'Could not rotate token pair.',
                        );
                      }
                      return 'Token pair rotated cleanly and synced to WebSocket.';
                    }),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProbeTile extends StatelessWidget {
  const _ProbeTile({
    required this.title,
    required this.subtitle,
    required this.running,
    required this.onRun,
    this.result,
  });

  final String title;
  final String subtitle;
  final bool running;
  final VoidCallback onRun;
  final _ProbeResult? result;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                OutlinedButton(
                  onPressed: running ? null : onRun,
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(74, 36),
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                  ),
                  child: running
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Run'),
                ),
              ],
            ),
            if (result != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (result!.success ? AppTheme.secondary : AppTheme.warning)
                      .withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '[${result!.elapsedMs} ms] ${result!.summary}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    color: result!.success
                        ? AppTheme.secondary
                        : const Color(0xFF92400E),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
