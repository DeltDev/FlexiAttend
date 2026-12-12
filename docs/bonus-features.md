# Bonus Features — Live Notification & Employee Attendance Tracker

Companion to `docs/system-design.md` (architecture, ERD) and `docs/api-endpoints.md` (graded API
contract). This document specifies two **optional** features that sit outside the 40 points the test
statement asks for, and is written so they can be built on day 5 only if the graded scope is green.

| | |
|---|---|
| Status | **Partly built**: US-8.1, US-8.2, US-8.4 and US-8.5 are implemented and live-tested; US-8.3 (reminders, digest) and US-8.6 (demo, tests) are not |
| Jira | EPIC 8 — `KAN-39`; stories `KAN-40` … `KAN-45` |
| Services | `apps/attendance` (:3002) for all backend work; `apps/auth-employee` untouched; SPA for both UIs |
| New tables | `notifications` (1) — migration `005-notifications.sql`; the tracker adds none |
| New endpoints | 7 notification routes + 1 tracker route, all under `/api` |
| New dependencies | `@nestjs/schedule` (backend). `EventSource` is native, so the frontend gains nothing |
| Builds on | Epic 1 (schema, envelope, `libs/common`), Epic 2 (JWT + roles), Epic 4 (attendance rows) |
| Removable | Nothing graded imports it: delete `NotificationModule`, the tracker handler and two nav items, and Epics 1–7 build unchanged |

**Why these two.** One is the only feature in the whole test that proves a push channel — the thing a
"microservices concept" reviewer wants to see and the thing that is easiest to fake with a polling
timer. The other turns the attendance table into a decision: an employee reads a month at a glance
instead of counting rows.

**Guiding rule.** Both features are read-mostly and additive. Neither changes an existing request,
response or route, so building them last cannot regress the graded demo.

---

## 1. Scope at a glance

| Story | Jira | Feature | Endpoints | Points |
|---|---|---|---|---|
| US-8.1 | `KAN-40` | Notification table, service, list API | `GET /notifications`, `GET /notifications/unread-count`, `PUT /notifications/:id/read`, `PUT /notifications/read-all` | 2 |
| US-8.2 | `KAN-41` | Live push to the SPA | `POST /notifications/stream-ticket`, `GET /notifications/stream` | 3 |
| US-8.3 | `KAN-42` | Reminders and HRD digest | — (4 cron jobs) | 2 |
| US-8.4 | `KAN-43` | Tracker API | `GET /attendance/tracker` | 2 |
| US-8.5 | `KAN-44` | Tracker screen | — (UI) | 3 |
| US-8.6 | `KAN-45` | Demo, tests, docs | `POST /notifications/test` | 1 |
| | | | **8 routes + 4 jobs** | **13** |

### Conventions inherited from `docs/api-endpoints.md`

| Topic | Rule |
|---|---|
| Base URL | `http://localhost:8080/api` — one public port; both features live in the attendance service |
| Auth | `Authorization: Bearer <jwt>`; **stream route is the documented exception** (ticket in the query string, see §2.3) |
| Roles | `EMPLOYEE`, `HRD_ADMIN` from `users.role` |
| Success (single) | The resource object, camelCase |
| Success (list) | `{ "data": [ ... ], "meta": { "page": 1, "limit": 20, "total": 42, "totalPages": 3 } }` |
| Error | `{ "statusCode": 400, "error": "Bad Request", "message": ["..."], "path": "/api/...", "timestamp": "2026-12-08T03:12:44.120Z" }` — `message` always an array, Bahasa Indonesia |
| Route order | `/notifications/unread-count` and `/notifications/read-all` must be registered **before** `/notifications/:id/read`; `/attendance/tracker` before `/attendance/:id`. Otherwise `read-all` and `tracker` are parsed as UUIDs and answer 400 |
| Ids | UUID v4; malformed → 400, valid but unknown → 404 |
| Time | Instants stored and returned UTC; "today", "work date" and every cron fire are Asia/Jakarta |
| Validation | class-validator DTOs, `whitelist: true, forbidNonWhitelisted: true, transform: true` |

---

## 2. Feature 1 — Live notification

### 2.1 Behaviour

An employee or HRD admin receives notifications in the app without refreshing. Every notification is
**persisted first and pushed second**: the stream is a delivery channel, never the source of truth, so
a client that was offline catches up by reading the list. That single rule is what makes reconnect,
multi-tab and "did I miss it" cases boring.

### 2.2 Event catalogue

| Type | Trigger | Audience | `dedupe_key` | `payload` |
|---|---|---|---|---|
| `CHECK_IN_REMINDER` | cron 08:45 WIB, work day, active employee with no row for today | employee | `work_date` | `{ "workDate": "2026-12-08" }` |
| `CHECK_OUT_REMINDER` | cron 17:00 WIB, work day, record with `check_out_at IS NULL` | employee | `work_date` | `{ "workDate": "2026-12-08", "checkInAt": "..." }` |
| `CHECK_IN_CONFIRMED` | after `POST /attendance/check-in` commits | employee | `checkin:<attendanceId>` | `{ "attendanceId": "...", "status": "LATE", "checkInAt": "..." }` |
| `CHECK_OUT_CONFIRMED` | after `POST /attendance/check-out` commits | employee | `checkout:<attendanceId>` | `{ "attendanceId": "...", "durationMinutes": 480 }` |
| `MISSING_CHECKOUT_ALERT` | cron 17:15 WIB | every `HRD_ADMIN` | `work_date` | `{ "openCount": 4 }` |
| `DAILY_DIGEST` | cron 18:00 WIB | every `HRD_ADMIN` | `work_date` | `{ "present": 18, "late": 3, "absent": 2, "totalActive": 23 }` |

Notifications are written in the **same transaction** as the attendance change that caused them, so a
rolled-back check-in cannot leave a "you checked in" toast behind. Cron jobs have no attendance
transaction to join and run their own.

### 2.3 Delivery — why SSE, and why a ticket

**SSE over WebSocket.** The traffic is one-directional, text, and needs no client→server channel. SSE
is plain HTTP, survives the existing Nginx proxy, needs no dependency on either side, and reconnects
by itself. A gateway (`@nestjs/websockets` + socket.io) would add two packages, a second protocol and a
handshake to debug for a feature that only pushes.

**Ticket over `?access_token=`.** `EventSource` cannot set an `Authorization` header. Putting the JWT
in the query string would write a full-privilege token into proxy logs, browser history and Referer
headers. Instead the SPA trades its JWT for a 60-second, single-use ticket bound to `sub`:

```
1. POST /api/notifications/stream-ticket   (Bearer JWT)  → { ticket, expiresAt }
2. GET  /api/notifications/stream?ticket=… (no header)   → text/event-stream
3. On error/close: fetch a fresh ticket, reopen. Reuse of a ticket is 401 by design.
```

Ticket store is an in-memory `Map<ticket, {sub, expiresAt, used}>` with a 60-second sweep. **This is
the documented scaling limit:** one container per service (what `docker compose` runs) is correct; a
second replica needs Redis or a sticky session. Say so in the README rather than pretending
otherwise.

<!-- Source: diagrams/11-sequence-notification-stream.mmd -->

```mermaid
sequenceDiagram
    actor E as Employee (SPA)
    participant A as auth-employee :3001
    participant T as attendance :3002
    participant D as Oracle

    E->>A: POST /api/auth/login
    A-->>E: 200 { accessToken }
    E->>T: POST /api/notifications/stream-ticket (Bearer)
    T->>T: verify JWT, mint ticket (60 s, single use, bound to sub)
    T-->>E: 200 { ticket, expiresAt }
    E->>T: GET /api/notifications/stream?ticket=...
    T->>D: SELECT notifications WHERE user_id = sub
    T-->>E: event: unread-count
    loop every 25 s
        T-->>E: heartbeat comment
    end
    Note over T: a check-in commits a row
    T->>D: INSERT notification (dedupe_key = work_date)
    T-->>E: event: notification + event: unread-count
    Note over E: connection drops
    E->>T: POST /api/notifications/stream-ticket (fresh)
    E->>T: GET /api/notifications/stream?ticket=<new>
    E->>T: GET /api/notifications?unreadOnly=true (catch up)
```

### 2.4 Wire format

```
retry: 5000

event: unread-count
data: {"unread":3}

event: notification
id: 8f14e45f-ceea-467a-9fda-1c0f0b6f1d21
data: {"id":"8f14e45f-...","type":"CHECK_IN_CONFIRMED","title":"Absen masuk tercatat","body":"Kamu tercatat masuk pukul 08:57 WIB.","readAt":null,"createdAt":"2026-12-08T01:57:12.000Z"}

: heartbeat 2026-12-08T03:12:44.120Z
```

- `id:` is the notification id, but **`Last-Event-ID` replay is not implemented** — the client refetches
  the list on open instead. One mechanism for catching up, not two.
- `retry: 5000` is advisory; the hook reconnects manually because a spent ticket would 401 on retry.
- If the JWT's 8-hour life ends mid-stream, the server closes the connection after the current write;
  the client's next ticket request answers 401 and the SPA sends the user to `/login`.

### 2.5 Endpoints

#### `POST /api/notifications/stream-ticket`

| | |
|---|---|
| Auth | Bearer JWT, any role |
| Requirements | Mint a 32-byte random hex ticket bound to `sub`; 60 s TTL; single use; store in memory with a sweep; throttle 10 per minute per user |
| Success | **200** `{ "ticket": "9f2c…", "expiresAt": "2026-12-08T03:13:44.000Z" }` |

| Case | From | Code | `message` |
|---|---|---|---|
| No/!malformed/expired token | user | 401 | `["Sesi tidak valid, silakan login ulang"]` |
| Deactivated account (token minted before deactivation) | server | 401 | same |
| More than 10 tickets in a minute | user | 429 | `["Terlalu banyak permintaan, coba lagi sebentar"]` |

#### `GET /api/notifications/stream?ticket=…`

| | |
|---|---|
| Auth | **Ticket only** — a JWT in the query string is rejected with 400 (this endpoint never reads `Authorization`) |
| Requirements | Validate and **spend** the ticket before writing headers; register the response in `SseHub` under `sub`; send current `unread-count` immediately; heartbeat comment every 25 s; `Content-Type: text/event-stream`, `Cache-Control: no-store`, `X-Accel-Buffering: no`; remove the subscription on `req.close` |
| Success | **200** endless `text/event-stream` |
| Non-goal | No backfill of history, no bidirectional messages, no binary payloads |

| Case | From | Code | Response |
|---|---|---|---|
| Missing, malformed, expired, spent or foreign ticket | user | 401 | JSON error envelope (headers not yet sent, so a normal 401 body is correct) |
| Ticket valid, connection opens | — | 200 | stream |
| Client disconnects | network | — | subscription removed, no log spam |
| Oracle unavailable while writing a notification | server | — | event not sent; row absent; client still catches up from the list |

> Register the route with plain `res.write` (or `@Sse`), never a `return` that Nest buffers. If the
> stream is buffered, the demo "works" only after the connection closes — which is never.

#### `GET /api/notifications?unreadOnly=&page=&limit=`

| | |
|---|---|
| Auth | Bearer JWT |
| Requirements | Filter by `user_id = sub`; `unreadOnly=true` → `read_at IS NULL`; order `created_at DESC`; `page` ≥ 1, `limit` 1–100 (default 20); use `idx_notification_user_unread` |
| Success | **200** `{ "data": [ Notification ], "meta": { "page": 1, "limit": 20, "total": 42, "totalPages": 3 } }` |

`Notification` shape:

```json
{
  "id": "8f14e45f-ceea-467a-9fda-1c0f0b6f1d21",
  "type": "CHECK_OUT_REMINDER",
  "title": "Jangan lupa absen keluar",
  "body": "Kamu belum mencatat absen keluar untuk hari ini.",
  "payload": { "workDate": "2026-12-08", "checkInAt": "2026-12-08T01:57:12.000Z" },
  "readAt": null,
  "createdAt": "2026-12-08T10:00:00.000Z"
}
```

| Case | From | Code | `message` |
|---|---|---|---|
| `page=0`, `limit=500`, `unreadOnly=maybe` | user | 400 | field-specific, e.g. `["limit tidak boleh lebih dari 100"]` |
| No token | user | 401 | `["Sesi tidak valid, silakan login ulang"]` |
| No rows | — | 200 | `{ "data": [], "meta": { ..., "total": 0, "totalPages": 0 } }` |

#### `GET /api/notifications/unread-count`

| | |
|---|---|
| Auth | Bearer JWT |
| Requirements | `COUNT(*) WHERE user_id = sub AND read_at IS NULL`; cheap enough to call on every bell mount |
| Success | **200** `{ "unread": 3 }` |

Errors: 401 only.

#### `PUT /api/notifications/:id/read`

| | |
|---|---|
| Auth | Bearer JWT |
| Requirements | `UPDATE … SET read_at = SYS_EXTRACT_UTC(SYSTIMESTAMP) WHERE id = :id AND user_id = :sub AND read_at IS NULL`; **idempotent** — a second call leaves the original `read_at` and still answers 200; returns the updated row; pushes a fresh `unread-count` to the same user's open streams |
| Success | **200** the `Notification` object with `readAt` set |

| Case | From | Code | `message` |
|---|---|---|---|
| Malformed id | user | 400 | `["id tidak valid"]` |
| Unknown id | user | 404 | `["Notifikasi tidak ditemukan"]` |
| Valid id owned by another user | user | **404** (not 403 — ids must not be probeable) | `["Notifikasi tidak ditemukan"]` |
| Already read | — | 200 | unchanged `readAt` |
| No token | user | 401 | `["Sesi tidak valid, silakan login ulang"]` |

#### `PUT /api/notifications/read-all`

| | |
|---|---|
| Auth | Bearer JWT |
| Requirements | Mark every unread row of `sub` in one statement; answer with the count; push `unread-count` = 0 |
| Success | **200** `{ "updated": 7 }` |

Errors: 401; 500 on DB failure.

#### `POST /api/notifications/test`

| | |
|---|---|
| Auth | Bearer JWT, **only when `NOTIFY_ENABLED=true` and `NODE_ENV !== production`** — otherwise **404** (the route does not exist rather than 403, so production does not advertise a demo hook) |
| Requirements | Create one `CHECK_IN_CONFIRMED` notification for the caller with a random `dedupe_key`, so the bell and stream can be demonstrated without waiting for 08:45 |
| Success | **201** the `Notification` object |

Errors: 403 when the feature is enabled but the caller's role is not allowed (never in practice);
404 when disabled; 429 if called more than 5 times a minute.

### 2.6 Data model

```sql
CREATE TABLE notifications (
  id          CHAR(36)       NOT NULL,
  user_id     CHAR(36)       NOT NULL,
  type        VARCHAR2(32)   NOT NULL,
  title       VARCHAR2(120)  NOT NULL,
  body        VARCHAR2(400)  NOT NULL,
  payload     VARCHAR2(1000) NOT NULL,
  dedupe_key  VARCHAR2(64)   NOT NULL,
  read_at     TIMESTAMP,
  created_at  TIMESTAMP      DEFAULT SYS_EXTRACT_UTC(SYSTIMESTAMP) NOT NULL,
  CONSTRAINT pk_notifications PRIMARY KEY (id),
  CONSTRAINT ck_notification_type CHECK (type IN (
    'CHECK_IN_REMINDER','CHECK_OUT_REMINDER','CHECK_IN_CONFIRMED',
    'CHECK_OUT_CONFIRMED','MISSING_CHECKOUT_ALERT','DAILY_DIGEST')),
  CONSTRAINT ck_notification_payload_json CHECK (payload IS JSON),
  CONSTRAINT fk_notification_user FOREIGN KEY (user_id)
    REFERENCES users(id) ON DELETE NO ACTION,
  CONSTRAINT uq_notification_dedupe UNIQUE (user_id, type, dedupe_key)
);

CREATE INDEX idx_notification_user_unread
  ON notifications (user_id, read_at, created_at DESC);
```

| Decision | Reason |
|---|---|
| `dedupe_key` + `UNIQUE (user_id, type, dedupe_key)` | Turns "we must never remind twice" into a database fact, not a code review promise. Duplicate insert → `ORA-00001` → swallowed as a no-op |
| `payload` as `VARCHAR2(1000)` with `CHECK (payload IS JSON)` | Deep-link context (attendance id, status, counts) without a column per event type; 26ai validates the JSON in the database. It is not a `CLOB` because every payload is a few short keys, well under 1000 bytes, and a `VARCHAR2` stores the value inline: the driver returns a plain string, so no LOB locator is opened or freed per row, and the JSON check still applies. A payload that outgrows the limit needs a migration, which is the correct signal that the event carries too much |
| No `updated_at` | A notification is immutable except `read_at`; the audit pair would be noise |
| `read_at` nullable `TIMESTAMP` | `NULL` **is** the unread state — no second boolean to fall out of sync |
| FK to `users` | Cross-service reference by id only. The attendance service still never writes `users` |
| No `deleted_at` | Retention is a maintenance query (§2.8), not a per-row soft delete |

### 2.7 Scheduler

`@nestjs/schedule` registers four jobs. All expressions are evaluated in `TZ` (default
`Asia/Jakarta`), so a UTC container still fires at the right local time.

| Job | Cron | Audience query | Points |
|---|---|---|---|
| Check-in reminder | `45 8 * * 1-5` | `employees JOIN users` where `employment_status='ACTIVE'`, `is_active=1`, weekend excluded, **no** attendance row for today | 08:45 |
| Check-out reminder | `0 17 * * 1-5` | same, where today's row exists with `check_out_at IS NULL` | 17:00 |
| Missing-checkout alert | `15 17 * * 1-5` | count of open rows today → every `HRD_ADMIN` | 17:15 |
| Daily digest | `0 18 * * 1-5` | same aggregate as `GET /attendance/summary` | 18:00 |

| Rule | Detail |
|---|---|
| Idempotency | `dedupe_key = work_date`; running a job twice, restarting the service or running a second replica yields one row |
| Scope | Only `employment_status = ACTIVE` **and** `users.is_active = 1` employees are nudged |
| Numbers | The digest reuses the summary query, so the notification and the HRD screen cannot disagree |
| Kill switch | `NOTIFY_ENABLED=false` registers no jobs and makes `/notifications/test` 404 |
| Clock | Jobs take `now` from a `ClockService` so tests can freeze 08:45 instead of waiting for it |

### 2.8 Config

| Key | Default | Used by |
|---|---|---|
| `NOTIFY_ENABLED` | `true` | job registration, `POST /notifications/test` |
| `TZ` | `Asia/Jakarta` | all cron expressions, work-date derivation |
| `NOTIFY_CHECKIN_CRON` | `45 8 * * 1-5` | check-in reminder |
| `NOTIFY_CHECKOUT_CRON` | `0 17 * * 1-5` | check-out reminder |
| `SSE_HEARTBEAT_MS` | `25000` | stream heartbeat |
| `SSE_TICKET_TTL_SECONDS` | `60` | ticket lifetime |
| `WORK_DAYS` | `MON,TUE,WED,THU,FRI` | reminders + tracker |
| `CHECK_IN_OPEN` / `WORK_START` / `WORK_END` | `08:00` / `09:00` / `17:00` | check-in window (existing) / check-out reminder |

Retention (documented, not automated):

```sql
DELETE FROM notifications
 WHERE read_at IS NOT NULL
   AND created_at < SYS_EXTRACT_UTC(SYSTIMESTAMP) - INTERVAL '90' DAY;
```

### 2.9 Frontend

| Piece | Behaviour |
|---|---|
| `useNotificationStream` | Fetches a ticket, opens `EventSource`, adds the notification to the list state, reconnects with a **new** ticket on error (never `EventSource`'s built-in retry with a spent one) |
| `NotificationBell` | Topbar button with unread badge (99+ cap), popover list, "Tandai semua dibaca"; refetches on open; **no polling timer anywhere** |
| Toasts | Only `CHECK_IN_CONFIRMED` / `CHECK_OUT_CONFIRMED` toast — reminders stay in the bell so they do not interrupt typing |
| Multi-tab | Each tab holds its own stream; `read-all` in one tab pushes `unread-count: 0` to the others |
| Logout | Close the stream before clearing the token, otherwise the reconnect loop hammers `/stream-ticket` with a dead token |
| Nginx | `proxy_buffering off; proxy_read_timeout 1h;` for `/api/notifications/stream`, plus `X-Accel-Buffering: no` from the service |

---

## 3. Feature 2 — Employee attendance tracker

### 3.1 What it is

A personal, read-only projection of the employee's own attendance for a period: one cell per calendar
day plus totals. It is **not** a new table and **not** a write path — every number is derived from
`attendances` at read time, so a corrected record changes the tracker immediately.

### 3.2 Definitions

| Term | Definition |
|---|---|
| Working day | A day whose weekday is in `WORK_DAYS` (default Mon–Fri). **No holiday calendar** — see §5 |
| Expected days | Working days in the range, clipped to `max(from, employees.joined_at)` … `min(to, today)` |
| Attended days | Days with a row: `PRESENT` + `LATE` |
| Attendance rate | `attendedDays / expectedDays × 100`, one decimal; `0` when `expectedDays = 0` (never `NaN`) |
| Punctuality rate | `presentDays / attendedDays × 100`, one decimal; `0` when nobody attended |
| Total minutes | `SUM(duration_minutes)` over completed days |
| Average minutes | `AVG(duration_minutes)` over completed days only (a day still open contributes nothing) |
| Current streak | Consecutive working days with a row, ending at the most recent working day ≤ today. Today counts only if a row already exists, so a morning without a check-in does not break yesterday's streak |
| Longest streak | Longest such run inside the requested range |

### 3.3 Endpoint

#### `GET /api/attendance/tracker?from=&to=`

| | |
|---|---|
| Auth | Bearer JWT, **`EMPLOYEE` only** — `HRD_ADMIN` gets 403; HRD already has the monitoring list, and a tracker without an employee record is meaningless |
| Requirements | Range defaults to the current month in Asia/Jakarta; `from ≤ to`; span ≤ 366 days; one aggregate query over `attendances` using `idx_attendance_employee_date` plus `employees.joined_at`; `employee_id` always from the token, **never** a query parameter |
| Success | **200** (shape below) |

```json
{
  "range": { "from": "2026-12-01", "to": "2026-12-31" },
  "totals": {
    "expectedDays": 22,
    "attendedDays": 18,
    "presentDays": 16,
    "lateDays": 2,
    "absentDays": 4,
    "attendanceRate": 81.8,
    "punctualityRate": 88.9,
    "totalMinutes": 8640,
    "averageMinutes": 480
  },
  "streak": { "current": 5, "longest": 9 },
  "days": [
    { "date": "2026-12-07", "status": "PRESENT", "expected": true, "checkInAt": "2026-12-07T00:57:00.000Z", "checkOutAt": "2026-12-07T09:03:00.000Z", "durationMinutes": 486 },
    { "date": "2026-12-06", "status": "OFF_DAY", "expected": false, "checkInAt": null, "checkOutAt": null, "durationMinutes": null }
  ]
}
```

`days` covers **every** calendar day of the range exactly once, most recent first.

| `status` | Meaning | `expected` |
|---|---|---|
| `PRESENT` | Row exists, `status = PRESENT`, `check_out_at` set | `true` |
| `LATE` | Row exists, `status = LATE` | `true` |
| `IN_PROGRESS` | Today, row exists, `check_out_at IS NULL` | `true` |
| `ABSENT` | Working day **strictly before today**, no row | `true` |
| `NOT_STARTED` | Today, working day, no row | `true` |
| `OFF_DAY` | Weekday not in `WORK_DAYS`, or a day before `joined_at` | `false` |
| `FUTURE` | After today | `false` |

> `expected` is the flag that drives `expectedDays`. Days before `joined_at` are `OFF_DAY` with
> `expected: false`, so a new hire is never shown a month of absences.

| Case | From | Code | `message` |
|---|---|---|---|
| `from` after `to` | user | 400 | `["Tanggal awal tidak boleh setelah tanggal akhir"]` |
| Malformed date (`2026-13-01`, `07/12/2026`) | user | 400 | `["Format tanggal harus YYYY-MM-DD"]` |
| Span over 366 days | user | 400 | `["Rentang tanggal maksimal 366 hari"]` |
| No token / expired | user | 401 | `["Sesi tidak valid, silakan login ulang"]` |
| `HRD_ADMIN` token | user | 403 | `["Hanya karyawan yang dapat mengakses pelacak kehadiran"]` |
| Employee has no `employees` row (orphan account) | server | 404 | `["Data karyawan tidak ditemukan"]` |
| Oracle error | server | 500 | `["Terjadi kesalahan pada server"]` |

Query sketch (one statement, `:sub` from the token):

```sql
SELECT work_date, status, check_in_at, check_out_at, duration_minutes
  FROM attendances
 WHERE employee_id = :employeeId
   AND work_date BETWEEN :from AND :to
 ORDER BY work_date DESC;
```

Weekend/absent/streak classification happens in the service, not SQL, so the rules stay testable
against a frozen clock.

### 3.4 Frontend

| Piece | Behaviour |
|---|---|
| Route | `/tracker` — employee guard, sidebar item "Pelacak Kehadiran" |
| `CalendarHeatmap` | Hand-built, no chart library: 7-column month grid, one cell per day, status colour, legend, keyboard-focusable cells with a tooltip (date, times, duration) |
| KPI tiles | Tingkat kehadiran · Ketepatan waktu · Total jam kerja · Rata-rata durasi · Streak |
| Month switcher | `‹ Desember 2026 ›`, refetches `['tracker', from, to]` with `staleTime: 30s` |
| Day click | Opens the existing attendance detail (`/attendance/history` row) |
| Empty / new employee | Zeros, an empty-state line ("Belum ada data kehadiran") and an `OFF_DAY`-grey grid — never `NaN` |
| Accessibility | Cells are `<button>`s with `aria-label` carrying status and date, so colour is not the only channel; 360 px scrolls inside the card |
| Arithmetic | None in the component — every number comes from the response, so grid and tiles cannot disagree |

---

## 4. Build order

Boring-to-flashy, so each step is demoable on its own and nothing is blocked by the stream.

| # | Story | What ships | Verify by | Points |
|---|---|---|---|---|
| 1 | `KAN-40` | Migration 004, `NotificationService`, 4 read routes | `curl` list → mark read → unread-count 0 | 2 |
| 2 | `KAN-42` | 4 cron jobs, kill switch | invoke each job twice, count rows = 1 per user/type | 2 |
| 3 | `KAN-43` | `GET /attendance/tracker` | compare totals against `/attendance/me` | 2 |
| 4 | `KAN-41` | Ticket + SSE + bell | two tabs, one check-in, second bell within 1 s | 3 |
| 5 | `KAN-44` | `/tracker` screen | month switch, empty month, keyboard tab-through | 3 |
| 6 | `KAN-45` | Test endpoint, seed, tests, README section | 60-second script on a clean DB | 1 |
| | | | | **13** |

Step 4 last among the backend pieces: reminders and the tracker are useful even if SSE has to be cut
for time, and the bell degrades to "list on open" without a single change elsewhere.

---

## 5. Non-goals and known limits

| Not doing | Why |
|---|---|
| Holiday calendar / `work_calendar` table | Would need a second reference table, an HRD screen and seed data for a bonus. Working days are Mon–Fri; a public holiday therefore shows as `ABSENT`. Documented, not hidden |
| Overtime, leave requests, corrections | Each is a product feature with its own approval flow, not a tracker |
| Push to the OS (web push / FCM) | Needs service workers, VAPID keys and a permission prompt — no reviewer will grant it in a demo |
| Email or WhatsApp delivery | Out of scope; `NOTIFY_ENABLED` only covers in-app |
| WebSocket / chat | SSE covers the requirement; a bidirectional channel would be scaffolding |
| Replay via `Last-Event-ID` | Two catch-up mechanisms (stream replay and list refetch) drift; we keep one |
| Multi-instance tickets | In-memory Map is correct for one container; Redis is the documented upgrade path |
| Automatic retention | Documented SQL, run manually. A cron deleting audit rows is a worse default than a slow table |
| Changing the graded ERD | `notifications` is **deliberately absent** from `docs/diagrams/04-erd.mmd` and the ERD section of `docs/system-design.md`; if the bonus ships, add the snippet from §2.6 there and say so in the README |

## 6. Demo script (60 seconds)

| # | Do | Expect |
|---|---|---|
| 1 | `docker compose up -d`, login as `employee@flexi.test` | dashboard, bell shows unread |
| 2 | `curl -X POST /api/notifications/test -H "Bearer …"` | bell badge +1 within a second, toast |
| 3 | Check in with a photo | `CHECK_IN_CONFIRMED` in the bell, second tab updates without refresh |
| 4 | Open `/tracker` | month grid, tiles, current streak |
| 5 | Switch month | empty-state or data, tiles consistent |
| 6 | `NOTIFY_ENABLED=false`, restart | no jobs registered, `/notifications/test` → 404 |

## 7. Risks

| Risk | Mitigation |
|---|---|
| SSE buffered by Nginx → events arrive at once at close | `X-Accel-Buffering: no` + `proxy_buffering off`; verified in the compose stack, not only `nest start` |
| Cron fires in UTC inside a container | `timeZone: TZ` on every `@Cron`, asserted by a test with a frozen clock |
| Duplicate reminders after a restart | Unique dedupe index; `ORA-00001` swallowed |
| Ticket Map grows unbounded | 60-second sweep + single use + per-user throttle |
| Tracker numbers disagree with the history table | Tracker reuses the same `duration_minutes` column; a test asserts `totalMinutes` equals the sum from `/attendance/me` |
| Bonus work eats the graded budget | 13 points, day 5 only, and `NOTIFY_ENABLED=false` disables the whole feature without a revert |

---

*Nothing in this document has been executed: no migration, endpoint, cron job or stream exists yet.
The workspace has no Docker, so even the graded stack has not been booted here.*
