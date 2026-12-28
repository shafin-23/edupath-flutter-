import 'app_database_base.dart';
import 'app_database_io.dart'
    if (dart.library.js_interop) 'app_database_web.dart' as platform;

export 'app_database_base.dart';

/// Platform-aware entry point for local persistence:
/// - Android / iOS / Desktop / Tests: SQLite (`SqliteAppDatabase`)
/// - Web (Chrome): `localStorage`-backed store (`WebAppDatabase`)
typedef AppDatabase = AppDatabaseBase;

class AppDatabaseFactory {
  const AppDatabaseFactory._();

  static Future<AppDatabase> open() => platform.openPlatformDatabase();
  static Future<AppDatabase> openInMemory() =>
      platform.openPlatformInMemoryDatabase();
}
