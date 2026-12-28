/// Live status of the offline-first sync engine surfaced in the UI.
enum SyncStatus { idle, syncing, offline, error }

class SyncState {
  const SyncState({
    this.status = SyncStatus.idle,
    this.pendingCount = 0,
    this.lastSyncedAt,
    this.lastError,
    this.lastRejectedMessage,
  });

  final SyncStatus status;
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final String? lastError;
  final String? lastRejectedMessage;

  SyncState copyWith({
    SyncStatus? status,
    int? pendingCount,
    DateTime? lastSyncedAt,
    String? lastError,
    bool clearError = false,
    String? lastRejectedMessage,
    bool clearRejected = false,
  }) {
    return SyncState(
      status: status ?? this.status,
      pendingCount: pendingCount ?? this.pendingCount,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      lastError: clearError ? null : (lastError ?? this.lastError),
      lastRejectedMessage: clearRejected
          ? null
          : (lastRejectedMessage ?? this.lastRejectedMessage),
    );
  }
}

class SyncRunResult {
  const SyncRunResult({
    this.pushedCount = 0,
    this.pulledCount = 0,
    this.conflictCount = 0,
    this.rejectedMessages = const [],
  });

  final int pushedCount;
  final int pulledCount;
  final int conflictCount;
  final List<String> rejectedMessages;
}
