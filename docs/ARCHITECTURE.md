# Architecture & Technical Decisions

This document explains how **EduPath** keeps the student experience predictable on unreliable mobile networks.

## 1. Local SQLite as Single Source of Truth

UI screens never bind directly to raw REST responses for synced entities (`courses`, `lessons`, `enrollments`, `lesson_progress`, `notes`, `bookmarks`). Instead:

- Repositories read from SQLite (`AppDatabase`) and watch `db.changes`.
- Local writes happen immediately (optimistic UI) and enqueue an idempotent mutation in `sync_queue`.
- Background sync reconciles local rows with the server and emits a single DB change notification.

```mermaid
flowchart LR
    UI["Flutter UI (Riverpod)"] -->|Reads| DB["SQLite (AppDatabase)"]
    UI -->|Optimistic Write + Outbox| DB
    DB -->|Notifies on commit| UI
    Sync["SyncEngine"] -->|1. POST /sync/push| API["LMS REST API"]
    Sync -->|2. GET /sync/pull?cursor=...| API
    API -->|Delta + cursor tx| DB
    WS["WsClient (wss://.../ws)"] -->|sync.changed / order.updated| Sync
    Net["ConnectivityService"] -->|Back online| Sync
```

### Why local JOINs instead of cached snapshot counts?
Per the API sync contract, `isBookmarked`, `isEnrolled`, and course completion counts on the `course` record are snapshots. `CourseRepository` computes these via SQLite JOINs against `enrollments`, `bookmarks`, `lessons`, `lesson_progress`, and `downloaded_media`, so toggling a bookmark or completing a lesson offline updates every screen accurately without waiting for a server round-trip.

## 2. Offline Sync Engine (`lib/core/sync/sync_engine.dart`)

1. **Coalesced Outbox:** Rapid playback position saves (`progress.upsert`) and note edits (`note.upsert`) replace any earlier unsent mutation for the same `(type, entity_id)`, preventing queue bloat when a student scrubs a video offline.
2. **Idempotent Push:** `POST /sync/push` sends batches of up to 100 mutations with device-generated UUID `mutationId`s. Each result is handled individually:
   - `applied`: stores server `record` and deletes the queue entry.
   - `conflict`: adopts the newer server `record` and clears the queue entry so the student is never blocked by a stuck mutation.
   - `rejected`: rolls back the local optimistic row (e.g., an enrollment rejected with `PAYMENT_REQUIRED`) and surfaces `error.message`.
3. **Atomic Cursor Pull:** `GET /sync/pull` loops while `hasMore == true`. Each page's upserts/deletes and the returned `cursor` are committed in **one SQLite transaction**. If the server responds with `400 INVALID_CURSOR`, the cursor resets and a clean full pull runs automatically.
4. **User Isolation on Logout:** Because a sync cursor belongs to one account, logout always wipes SQLite tables, secure tokens, and offline media files — even if the remote `/auth/logout` request cannot reach the server.

## 3. Token Rotation & WebSocket Resilience

- **Single-Flight Refresh (`AuthInterceptor`):** The backend invalidates the entire session if a refresh token is reused (`REFRESH_TOKEN_REUSED`). Concurrent `401 TOKEN_EXPIRED` responses share a single `Completer<StoredSession?>`, guaranteeing only one `/auth/refresh` call runs at a time.
- **WebSocket Sync (`WsClient`):** Authenticates via `{ type: "auth", data: { token } }`, pushes fresh tokens over the live socket when HTTP refreshes rotate the JWT, maintains NAT-friendly heartbeats (`ping`), and handles server close codes (`4401` refresh + reconnect, `4403` forced logout, `1001`/network drop exponential backoff).

## 4. Media Playback & Interruption Recovery

- **Offline first, HLS second:** `LessonPlayerScreen` checks `downloaded_media` first and plays directly from local storage when available. When streaming online, it prefers `hlsUrl` over direct MP4 URLs so playback adapts to fluctuating bandwidth.
- **Signed URL expiry:** If the player errors near `urlExpiresAt`, it silently re-requests `GET /lessons/{id}/playback` and resumes from the exact current second.
- **Lifecycle safety:** Playback position persists every 5 seconds while playing, on pause/seek, on `WidgetsBindingObserver` pause/inactive (incoming calls or app switches), and on screen exit.

## 5. Quiz Continuity

- Opening a quiz calls `POST /quizzes/{id}/attempts`, which resumes any active attempt.
- Every option tap writes to the local `quiz_drafts` SQLite table before calling `PUT /attempts/{id}/answers`. If connectivity drops mid-exam, reopening the quiz merges the local draft back into the active attempt.
- Countdown timers apply the `serverTime` clock offset from the attempt payload so incorrect device clocks do not cut exams short.
- Submitting after server auto-close (`409 ATTEMPT_CLOSED`) automatically loads the graded result via `GET /attempts/{id}`.

## 6. Key Trade-offs

- **`sqflite` + `sqflite_common_ffi` over code-generated ORMs:** Keeps build times fast, avoids generated boilerplate, makes SQL JOINs transparent for debugging, and allows running real in-memory SQLite tests directly in `flutter test`.
- **Plain Riverpod `Notifier` + immutable models over `freezed`/`riverpod_generator`:** Zero `build_runner` friction for reviewers cloning the repo, with clear, idiomatic Dart 3 code.
