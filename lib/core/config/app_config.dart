/// Runtime configuration for API endpoints, timeouts, and sync behavior.
///
/// Endpoints default to the hosted backend but can be overridden at build time
/// with `--dart-define=API_BASE_URL=...` and `--dart-define=WS_URL=...`.
class AppConfig {
  const AppConfig._();

  static const String apiBaseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://jobs-task-api.bornocode.com/api/v1',
  );

  static const String wsUrl = String.fromEnvironment(
    'WS_URL',
    defaultValue: 'wss://jobs-task-api.bornocode.com/ws',
  );

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration receiveTimeout = Duration(seconds: 25);
  static const Duration sendTimeout = Duration(seconds: 20);

  /// Backend `/sync/push` caps a single batch at 100 mutations.
  static const int syncPushBatchLimit = 100;

  /// Backend `/sync/pull` recommends up to 200 changes per page.
  static const int syncPullPageLimit = 200;

  /// How often playback position is persisted locally while a lesson is playing.
  static const Duration playbackPersistInterval = Duration(seconds: 5);

  /// Heartbeat interval to keep the WebSocket alive behind mobile NATs.
  static const Duration wsPingInterval = Duration(seconds: 25);
}
