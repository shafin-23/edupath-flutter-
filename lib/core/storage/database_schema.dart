/// Normalized SQLite schema acting as the local single source of truth.
///
/// The six synced tables (`courses`, `lessons`, `enrollments`, `lesson_progress`,
/// `notes`, `bookmarks`) mirror the `/sync/pull` entity set. Local changes are
/// written immediately to these tables and enqueued in `sync_queue` so the UI
/// stays responsive even with zero connectivity.
class DatabaseSchema {
  const DatabaseSchema._();

  static const int version = 1;
  static const String dbName = 'edupath_student.db';

  static const List<String> createStatements = [
    '''
    CREATE TABLE courses (
      id TEXT PRIMARY KEY,
      title TEXT NOT NULL,
      description TEXT NOT NULL,
      category TEXT NOT NULL,
      level TEXT NOT NULL,
      status TEXT NOT NULL,
      thumbnail_url TEXT,
      instructor_id TEXT NOT NULL,
      instructor_name TEXT NOT NULL,
      lesson_count INTEGER NOT NULL DEFAULT 0,
      student_count INTEGER NOT NULL DEFAULT 0,
      price INTEGER NOT NULL DEFAULT 0,
      rating_average REAL,
      rating_count INTEGER NOT NULL DEFAULT 0,
      rev INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE lessons (
      id TEXT PRIMARY KEY,
      course_id TEXT NOT NULL,
      title TEXT NOT NULL,
      type TEXT NOT NULL,
      content TEXT,
      media_id TEXT,
      duration_seconds INTEGER,
      position INTEGER NOT NULL DEFAULT 0,
      is_preview INTEGER NOT NULL DEFAULT 0,
      is_locked INTEGER NOT NULL DEFAULT 0,
      rev INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE enrollments (
      id TEXT PRIMARY KEY,
      course_id TEXT NOT NULL UNIQUE,
      rev INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE lesson_progress (
      id TEXT PRIMARY KEY,
      lesson_id TEXT NOT NULL UNIQUE,
      position_seconds INTEGER NOT NULL DEFAULT 0,
      status TEXT NOT NULL DEFAULT 'in_progress',
      rev INTEGER NOT NULL DEFAULT 0,
      client_updated_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE notes (
      id TEXT PRIMARY KEY,
      lesson_id TEXT NOT NULL,
      body TEXT NOT NULL,
      at_seconds INTEGER,
      rev INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    '''
    CREATE TABLE bookmarks (
      id TEXT PRIMARY KEY,
      course_id TEXT NOT NULL UNIQUE,
      rev INTEGER NOT NULL DEFAULT 0,
      created_at TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    // Outbox queue for mutations made offline or awaiting server confirmation.
    '''
    CREATE TABLE sync_queue (
      mutation_id TEXT PRIMARY KEY,
      type TEXT NOT NULL,
      entity_id TEXT NOT NULL,
      payload_json TEXT NOT NULL,
      created_at TEXT NOT NULL,
      retry_count INTEGER NOT NULL DEFAULT 0,
      last_error TEXT
    )
    ''',
    // Key-value metadata (sync cursor, last successful sync timestamp).
    '''
    CREATE TABLE sync_meta (
      key TEXT PRIMARY KEY,
      value TEXT
    )
    ''',
    // Index of lessons downloaded for offline study.
    '''
    CREATE TABLE downloaded_media (
      lesson_id TEXT PRIMARY KEY,
      media_id TEXT NOT NULL,
      local_path TEXT NOT NULL,
      size_bytes INTEGER NOT NULL DEFAULT 0,
      mime_type TEXT NOT NULL,
      downloaded_at TEXT NOT NULL
    )
    ''',
    // Safety net for quiz answers if connectivity drops mid-exam.
    '''
    CREATE TABLE quiz_drafts (
      attempt_id TEXT PRIMARY KEY,
      quiz_id TEXT NOT NULL,
      answers_json TEXT NOT NULL,
      updated_at TEXT NOT NULL
    )
    ''',
    'CREATE INDEX idx_lessons_course_pos ON lessons (course_id, position)',
    'CREATE INDEX idx_notes_lesson ON notes (lesson_id, created_at)',
    'CREATE INDEX idx_progress_updated ON lesson_progress (updated_at DESC)',
    'CREATE INDEX idx_sync_queue_created ON sync_queue (created_at ASC)',
  ];

  static const List<String> allTables = [
    'courses',
    'lessons',
    'enrollments',
    'lesson_progress',
    'notes',
    'bookmarks',
    'sync_queue',
    'sync_meta',
    'downloaded_media',
    'quiz_drafts',
  ];
}
