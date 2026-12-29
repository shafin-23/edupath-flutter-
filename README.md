# EduPath — Offline-First Student Learning App

A focused Flutter mobile client designed to solve the day-to-day reliability, offline access, and study-continuity problems faced by students on unstable mobile networks.

## Problem Analysis & Priorities

After reviewing both the business challenges and the LMS backend API, I prioritized the four failure modes that directly cause student drop-off and support tickets:

| Student / Business Pain Point | Engineering Solution Implemented |
|---|---|
| **Unstable or dropping internet connections** | **SQLite single source of truth + delta sync** (`/sync/pull` & `/sync/push`) with full offline browsing of enrolled courses, cached syllabi, and offline media downloads (`/media/{id}/stream`). |
| **Interrupted study sessions & lost progress** | **Optimistic local-first writes + outbox queue**: playback timestamps save every 5 seconds and on app pause/backgrounding, auto-resume via `resumeAtSeconds`, and coalesce queued mutations per lesson. Quiz answers save locally and via `PUT /attempts/{id}/answers` before submission. |
| **Hard to find purchased/enrolled materials** | **Student-first navigation**: opens straight to **My Learning** with a 1-tap **Continue Learning** resume card, clear course completion bars computed from local rows, and an **Offline ready** filter. |
| **Unexpected errors, sudden logouts, and stale playback links** | **Typed API error handling & recovery**: single-flight refresh token rotation (preventing `REFRESH_TOKEN_REUSED` session revokes), bounded backoff retry for 5xx/429 `Retry-After`, silent `MEDIA_URL_EXPIRED` playback refresh, and WebSocket close-code recovery (`4401`/`4403`/`1001`). |

## Scope & Role-Based Workspaces

The core engineering investment focuses on the **offline-first student learning loop**, complemented by dedicated role-aware workspaces when signing in as an Instructor or Admin:

- **Student (`student@lms.test`):** Offline-first My Learning + Continue Learning resume card, Explore + Offline Bookmarks, HLS & downloaded Lesson Player, Offline Timestamped Notes, Interruption-Safe Quizzes, Paid Course Checkout, and Sync Health diagnostics.
- **Instructor (`instructor@lms.test`):** Role-scoped Analytics Dashboard (`GET /dashboard`), My Taught Courses (`draft` / `published` / `archived`), Course Creation, Lesson Authoring, Status Publishing, and Enrolled Student Progress viewer (`GET /courses/{id}/students`).
- **Admin (`admin@lms.test`):** Platform-wide Analytics Dashboard, All Courses management across instructors, and Users & Roles management (`GET /users`, `PATCH /users/{id}`).
- **Intentionally left out:** Live Course Chat, Assignment file uploads, and PDF Certificates — easy to plug into the existing feature-first structure without modifying the core sync or networking layers.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the data flow diagram, SQLite schema rationale, and trade-offs.

## Project Structure

```text
lib/
├── main.dart                     # App startup, error boundaries, SQLite init
├── app.dart                      # Lifecycle resume sync + global rejection notices
├── core/
│   ├── config/                   # API/WS endpoints and sync intervals
│   ├── media/                    # Offline lesson download manager
│   ├── network/                  # Dio client, single-flight refresh, retry, WS, connectivity
│   ├── router/                   # GoRouter with auth guard & stateful bottom tabs
│   ├── storage/                  # SQLite schema, DAO, and secure token storage
│   ├── sync/                     # Outbox push + cursor pull sync engine
│   ├── theme/                    # Material 3 theme
│   └── widgets/                  # Non-blocking connectivity banner & error/empty views
└── features/
    ├── auth/                     # Login, register, session expiry handling
    ├── courses/                  # My Learning, Continue Learning, Catalog, Course Detail
    ├── lessons/                  # HLS/offline player, auto-resume, offline study notes
    ├── notifications/            # Live WebSocket notifications inbox & unread badge
    ├── payments/                 # Paid course checkout & GET /orders/{id} verification
    ├── profile/                  # Sync health, offline queue inspector, resilience diagnostics
    ├── quizzes/                  # Server-clock timer, auto-save drafts, ATTEMPT_CLOSED recovery
    └── staff/                    # Instructor & Admin dashboards, course authoring, user management
```

## Getting Started

### Prerequisites
- Flutter SDK (tested on Flutter 3.50 / Dart 3.14)
- Android Emulator, iOS Simulator, or physical device

### Run the App

```bash
flutter pub get
flutter run
```

To point to a different backend environment without editing source files:

```bash
flutter run \
  --dart-define=API_BASE_URL=https://jobs-task-api.bornocode.com/api/v1 \
  --dart-define=WS_URL=wss://jobs-task-api.bornocode.com/ws
```

Demo accounts from the API documentation (`student@lms.test`, `instructor@lms.test`, and `admin@lms.test` with password `password123`) can be pre-filled via the quick-select chips on the Sign In screen.

## Verifying Offline & Reliability Flows

1. **Offline study & zero progress loss:** Sign in, open a course, download a lesson, turn on Airplane Mode, watch/complete lessons, bookmark a course, and write study notes. Notice the subtle offline banner tracking pending changes; turn networking back on and watch changes push and reconcile automatically.
2. **Interruption recovery:** Pause or force-close the app mid-lesson, reopen it, and tap **Resume** on the Home **Continue Learning** card to return to the exact timestamp.
3. **Quiz continuity:** Start a quiz, answer a few questions, close the screen or drop connectivity briefly, then reopen the quiz — your running attempt and local draft answers are restored automatically.
4. **In-app resilience verification:** Open **Profile → Diagnostics** to test `/health`, `/dev/slow`, `/dev/errors/429`, `/dev/errors/500`, and live single-flight `/auth/refresh` rotation, or tap **Pending offline changes** to inspect the live outbox sync queue.

## Verification & CI

```bash
flutter analyze
flutter test
```

A GitHub Actions workflow (`.github/workflows/ci.yml`) runs static analysis and the test suite on every push and pull request.
