# Dexa Fullstack Test — System Design Draft

*As of 2026-12-07 · Freebuff*

> [!NOTE]
> Every diagram below is written in **Mermaid**. GitHub, GitLab, Notion and VS Code (with the Markdown Preview Mermaid extension) render these fences as real diagrams. The same `mermaid` sources are also committed as standalone files in [`docs/diagrams/`](diagrams/) so they can be exported to PNG/SVG. Each diagram is paired with a table so the content is never locked inside the picture.

**Subject:** WFH Attendance application (employee) + Employee Monitoring application (HRD admin), as specified in `(50) Dexa Group - Fullstack Web Technical Test.pdf`.

---

## 1. Scope of this design

**In scope**

| # | Capability | Owner |
|---|---|---|
| 1 | Login with email + password, JWT session, role-based access | Employee, HRD Admin |
| 2 | WFH check-in that captures server date & time and a photo as proof | Employee |
| 3 | Check-out with optional second photo, worked-duration calculation | Employee |
| 4 | Own attendance history with date filter and photo preview | Employee |
| 5 | Employee master data: create, update, list/search, detail | HRD Admin |
| 6 | Attendance monitoring, **view only**, with filters and photo proof | HRD Admin |
| 7 | Daily summary (present / late / not checked in) | HRD Admin |

**Out of scope (stated explicitly so it is not read as an omission)**

GPS/geofencing, payroll integration, mobile apps, Excel export, self-registration, forgot-password email flow, multi-tenant, push notifications, production deployment.

## 2. Actors and system context

| Actor | Type | Description | Main needs |
|---|---|---|---|
| Employee | Human, primary | Staff member working from home | Log in, check in with photo, see own records |
| HRD Admin | Human, primary | HR staff | Maintain employee master data, inspect attendance, never edit it |
| Attendance service (internal) | System, secondary | Second microservice; verifies JWTs issued by the auth service | Serve attendance read/write APIs |
| File storage (internal) | System, secondary | Local disk or S3-compatible bucket behind a storage interface | Persist and stream photo evidence |

## 3. Technical baseline

| Layer | Decision | Why |
|---|---|---|
| Backend | NestJS 12 + TypeScript, monorepo | Mandated by the test |
| Services | `auth-employee` (:3001), `attendance` (:3002), shared `libs/common` | Satisfies the "microservices concept" objective with a real boundary, not a fake one |
| Database | Oracle Database 23ai Free (AL32UTF8, `oracledb` driver) + TypeORM entities/migrations | "Prefer Oracle, MySQL"; Oracle is the chosen target and migrations prove a designed schema |
| Auth | JWT HS256, 8h expiry, `role` claim, bcrypt hashing | Stateless, simple, reviewable |
| Frontend | React 19 + Vite + TypeScript + Mantine 8 + React Router | Mandated React; the shared components in `src/components` sit on Mantine primitives |
| Storage | `StorageService` on the local disk volume, behind the service class | Keeps the test runnable offline; no cloud bucket is configured |
| Runtime | Docker Compose (Oracle Free + both services), Node 20 LTS | One command to run the whole stack |

## 4. Glossary

| Term | Meaning |
|---|---|
| Work date | Calendar day of the attendance in Asia/Jakarta, distinct from the UTC instant |
| Attendance record | One row per employee per work date; holds check-in/out instants and status |
| Photo proof | Image uploaded at check-in (and optionally check-out), stored outside the DB, referenced by key |
| LATE | Check-in after the configured start time (default 09:00 Asia/Jakarta) |
| View only | HRD endpoints are GET-only for attendance; no create/update/delete route exists for that role |

## 5. Document index

| Section | Content |
|---|---|
| Requirements | Functional and non-functional requirements with IDs |
| Architecture | System architecture, deployment view, request sequences |
| ERD | Entities, attributes, constraints, indexes |
| DFD | Level 0 context and Level 1 data flow |
| Use Cases | Actor/use-case diagram and use-case catalogue |
| User Flow | Screen-by-screen flows for both roles, including error branches |
| Class Diagram | Domain entities, DTOs, services, guards, storage strategy |
| State Machine | Attendance record lifecycle, employee account lifecycle |
| Risks & Open Questions | Assumptions to confirm before implementation |

**Diagram files**

| File | Diagram |
|---|---|
| [`diagrams/01-system-architecture.mmd`](diagrams/01-system-architecture.mmd) | Container / system architecture |
| [`diagrams/02-sequence-login.mmd`](diagrams/02-sequence-login.mmd) | Sequence — login |
| [`diagrams/03-sequence-checkin.mmd`](diagrams/03-sequence-checkin.mmd) | Sequence — check-in with photo |
| [`diagrams/04-erd.mmd`](diagrams/04-erd.mmd) | ERD |
| [`diagrams/05-dfd-level-0.mmd`](diagrams/05-dfd-level-0.mmd) | DFD level 0 (context) |
| [`diagrams/06-dfd-level-1.mmd`](diagrams/06-dfd-level-1.mmd) | DFD level 1 |
| [`diagrams/07-use-case.mmd`](diagrams/07-use-case.mmd) | Use case diagram |
| [`diagrams/08-user-flow.mmd`](diagrams/08-user-flow.mmd) | User flow |
| [`diagrams/09-class-diagram.mmd`](diagrams/09-class-diagram.mmd) | Class diagram |
| [`diagrams/10-state-attendance.mmd`](diagrams/10-state-attendance.mmd) | State machine — attendance record |
| [`diagrams/11-state-employee-account.mmd`](diagrams/11-state-employee-account.mmd) | State machine — employee account |
| [`diagrams/12-state-session.mmd`](diagrams/12-state-session.mmd) | State machine — client session |

---

## Functional requirements

Priority: **M** = must (graded objective), **S** = should, **C** = could (stretch).

### Authentication and access control

| ID | Requirement | Pri |
|---|---|---|
| FR-A1 | A user logs in with e-mail plus password and receives a JWT (8h) with the user profile and role. | M |
| FR-A2 | Invalid credentials return 401 with one generic message; the response must not reveal whether the account exists. | M |
| FR-A3 | A deactivated account is refused with 403 even when the password is correct. | M |
| FR-A4 | After 5 failed attempts from one identifier/IP within 15 minutes, further attempts return 429. | S |
| FR-A5 | `GET /auth/me` returns the authenticated user and linked employee profile. | M |
| FR-A6 | Every non-public endpoint rejects requests without a valid token (401) and without the required role (403). | M |
| FR-A7 | Logout clears the client token; the server keeps no session state. | S |

### Employee master data (HRD)

| ID | Requirement | Pri |
|---|---|---|
| FR-E1 | HRD lists employees with search (name, email), filters (position, employment status), sorting and pagination (default 20). | M |
| FR-E2 | HRD creates an employee together with a linked `EMPLOYEE` account and temporary password. | M |
| FR-E3 | HRD updates name, e-mail, phone, position, join date and employment status. | M |
| FR-E4 | HRD opens an employee detail page showing profile data and an attendance summary. | M |
| FR-E5 | Deactivating an employee blocks future logins while keeping historical attendance intact. | S |
| FR-E6 | E-mail is unique; validation errors are returned per field and rendered inline on the form. | M |
| FR-E7 | Positions exist as reference data (seeded), selectable in the employee form. | M |

### WFH attendance (employee)

| ID | Requirement | Pri |
|---|---|---|
| FR-T1 | The dashboard shows today's status: not checked in / checked in at HH:mm / completed. | M |
| FR-T2 | Check-in requires a photo (JPEG or PNG, ≤ 5 MB); the file is stored server-side and a reference is persisted. | M |
| FR-T3 | `check_in_at` is generated from the server clock; any client-supplied timestamp is ignored. | M |
| FR-T4 | At most one attendance record per employee per work date; a second check-in returns 409. | M |
| FR-T5 | A check-in after the configured start time (default 09:00 Asia/Jakarta) is stored as `LATE`, otherwise `PRESENT`. | M |
| FR-T6 | Check-out is allowed only once, only after a check-in on the same work date, and stores `check_out_at` plus worked duration. | M |
| FR-T7 | The employee lists own attendance filtered by date range and previews the photo proof. | M |
| FR-T8 | A photo is streamed only to its owner or to an HRD admin; there is no public file listing. | M |

### Attendance monitoring (HRD, view only)

| ID | Requirement | Pri |
|---|---|---|
| FR-M1 | HRD lists all attendance with date-range, employee and status filters and pagination. | M |
| FR-M2 | HRD opens a record showing check-in/out times, duration, status and photo proof. | M |
| FR-M3 | HRD sees a per-day summary: present, late, and employees with no record. | S |
| FR-M4 | No write endpoint for attendance is reachable by the HRD role (verified by a 403 test). | M |

### Frontend and system

| ID | Requirement | Pri |
|---|---|---|
| FR-U1 | Navigation and routes are derived from the token role; wrong-role routes render a 403 page. | M |
| FR-U2 | Every data view has loading, empty and error states; every mutation gives toast feedback. | M |
| FR-U3 | Layout works from 360 px upward. | M |
| FR-U4 | Destructive/state-changing actions (deactivate, confirm attendance) use a confirm dialog. | S |
| FR-U5 | Forms validate client-side with the same rules as the server DTOs. | M |
| FR-U6 | Photo input supports both camera capture and file selection with preview before submit. | S |

## Non-functional requirements

| ID | Category | Requirement |
|---|---|---|
| NFR-P1 | Performance | Attendance list (10k records) returns p95 ≤ 300 ms using the `(employee_id, work_date)` and `work_date` indexes. |
| NFR-P2 | Performance | A 5 MB upload completes in ≤ 3 s on a 5 Mbps link; images are lazy-loaded in tables. |
| NFR-P3 | Performance | First contentful paint ≤ 2 s on a simulated 4G profile; route-level code splitting. |
| NFR-S1 | Security | All business endpoints behind JWT + role guards; authorization re-checked server-side, never trusted from the UI. |
| NFR-S2 | Security | bcrypt (cost ≥ 10) password hashing; secrets only in env files; `.env.example` committed, `.env` ignored. |
| NFR-S3 | Security | Uploads validated by MIME type, magic bytes and size; randomized storage keys; no path traversal; no directory listing. |
| NFR-S4 | Security | CORS restricted to the SPA origin; rate limiting on auth endpoints; Helmet headers. |
| NFR-S5 | Security | Every input validated with class-validator whitelist DTOs; queries go through the ORM (no string concatenation). |
| NFR-R1 | Reliability | The unique `(employee_id, work_date)` constraint makes check-in idempotent under double taps or retries. |
| NFR-R2 | Reliability | Uniform error envelope `{statusCode, error, message[], path, timestamp}` (`message` always an array); no stack traces reach the client. |
| NFR-R3 | Reliability | Both services expose `/health`; startup fails fast when the DB is unreachable. |
| NFR-M1 | Maintainability | Monorepo with shared DTO types, ESLint + Prettier, unit tests for attendance rules, README explaining every decision. |
| NFR-M2 | Maintainability | "Microservices concept" shown with two independently bootable services, shared contracts, no shared database writes across boundaries. |
| NFR-C1 | Portability | Node 20 LTS + Oracle Database (`oracledb` driver) only; `docker compose up` boots DB and services; no MySQL dependency remains. |
| NFR-C2 | Correctness | Instants stored in UTC; work date and display computed in Asia/Jakarta to avoid midnight drift. |
| NFR-A1 | Auditability | Every record keeps `created_at` / `updated_at`; photo rows record uploader, kind and size. |
| NFR-U1 | Usability | UI copy in Bahasa Indonesia (statement language), identifiers/code in English. |
| NFR-U2 | Accessibility | Labels bound to inputs, visible focus states, AA contrast, keyboard-operable dialogs. |
| NFR-O1 | Observability | Structured JSON logs with request/correlation id per call. |

## Traceability

| Requirement group | Epic | Backlog stories |
|---|---|---|
| FR-A1 … FR-A7 | EPIC 2 — Authentication & RBAC | US-2.1, US-2.2, US-2.3 |
| FR-E1 … FR-E7 | EPIC 3 — Employee master data | US-3.1 … US-3.4 |
| FR-T1 … FR-T8 | EPIC 4 — WFH attendance | US-4.1 … US-4.4 |
| FR-M1 … FR-M4 | EPIC 5 — Attendance monitoring | US-5.1 … US-5.3 |
| FR-U1 … FR-U6 | EPIC 6 — Shell & custom components | US-6.1 … US-6.3 |
| NFR-* | EPIC 1 (foundation) + EPIC 7 (QA/delivery) | US-1.1 … US-1.3, US-7.1 … US-7.4 |

---

## System architecture (containers)

<!-- Source: diagrams/01-system-architecture.mmd -->

```mermaid
flowchart TB
    subgraph Client["Client tier"]
        SPA["React SPA (Vite + TS)<br/>Mantine · React Router"]
    end

    subgraph Edge["Edge"]
        NGX["Nginx / dev proxy<br/>static build + /api/*"]
    end

    subgraph SvcA["auth-employee service :3001"]
        AC["AuthController<br/>POST /auth/login · POST /auth/logout<br/>GET /auth/me"]
        EC["EmployeesController<br/>GET/POST /employees<br/>GET/PUT/DELETE /employees/:id<br/>GET /positions"]
        AS["AuthService<br/>bcrypt verify · JWT issue"]
        ES["EmployeesService"]
        AC --> AS
        EC --> ES
    end

    subgraph SvcB["attendance service :3002"]
        TC["AttendanceController<br/>POST /attendance/check-in | check-out<br/>GET /attendance/today | me<br/>GET /attendance/:id/photos/:kind"]
        MC["MonitoringController<br/>GET /attendance · /attendance/:id<br/>GET /attendance/summary (HRD)"]
        TS["AttendanceService<br/>one-per-day · late calc"]
        MS["MonitoringService"]
        ST["StorageService<br/>local disk under /app/uploads"]
        TC --> TS
        MC --> MS
        TS --> ST
    end

    DB[("Oracle Database 23ai Free<br/>users · employees · attendances")]
    FS[("Photo storage<br/>named docker volume")]
    JWT{{"JWT HS256<br/>shared secret in libs/common"}}

    SPA -->|"HTTPS + Bearer token"| NGX
    NGX --> AC
    NGX --> TC
    NGX --> MC
    AC --> DB
    EC --> DB
    TC --> DB
    MC --> DB
    ST --> FS
    AS -.->|"issues"| JWT
    TC -.->|"verifies"| JWT
    MC -.->|"verifies"| JWT
```

### Service responsibilities

| Service | Owns | Routes | Reads |
|---|---|---|---|
| `auth-employee` :3001 | `users`, `employees`, `positions` | `/health`, `/auth/login`, `/auth/logout`, `/auth/me`, `/employees` (`GET`/`POST`), `/employees/:id` (`GET`/`PUT`/`DELETE`), `/positions` | own tables |
| `attendance` :3002 | `attendances`, `attendance_photos` | `/health`, `/attendance/today`, `/attendance/check-in`, `/attendance/check-out`, `/attendance/me`, `/attendance/:id/photos/:kind`, `/attendance` (HRD list), `/attendance/:id`, `/attendance/summary` | own tables + read-only employee lookup via shared contract |
| `libs/common` | nothing (library) | guards, DTOs, filters, config | — |

> All routes above are served under the global `/api` prefix (`app.setGlobalPrefix('api')` on both services); the SPA/Nginx proxy forwards `/api/*` unchanged. Per-endpoint requests, success bodies and error cases live in `docs/api-endpoints.md`.

> [!IMPORTANT]
> "Microservices concept" is demonstrated by two independently bootable Nest applications with separate route prefixes, separate modules and a shared contract library — **not** by two services writing the same tables. The attendance service stores an `employee_id` reference and never mutates `users`/`employees`.

### Deployment view

| Container | Image | Port | Notes |
|---|---|---|---|
| `db` | `gvenzl/oracle-free:23-slim` | 1521 | volume `oracle-data`, service `FREEPDB1`, charset AL32UTF8 |
| `auth-service` | `node:20-alpine` build | 3001 | runs migrations on start |
| `attendance-service` | `node:20-alpine` build | 3002 | shares `uploads` volume with nginx |
| `web` | `nginx:alpine` | 8080 | serves the Vite build, proxies `/api` |

### Sequence — login

<!-- Source: diagrams/02-sequence-login.mmd -->

```mermaid
sequenceDiagram
    actor U as User
    participant W as React SPA
    participant A as auth-employee :3001
    participant D as Oracle
    U->>W: email + password
    W->>A: POST /auth/login
    A->>D: SELECT user by email
    D-->>A: user row (hash, role, is_active)
    alt invalid credentials
        A-->>W: 401 generic message
        W-->>U: inline error, field kept
    else inactive account
        A-->>W: 403 account disabled
    else valid
        A->>A: bcrypt.compare + sign JWT (8h, role)
        A-->>W: 200 { accessToken, user }
        W-->>U: route by role (EMPLOYEE → dashboard, HRD_ADMIN → monitoring)
    end
```

### Sequence — check-in with photo

<!-- Source: diagrams/03-sequence-checkin.mmd -->

```mermaid
sequenceDiagram
    actor E as Employee
    participant W as React SPA
    participant T as attendance :3002
    participant S as StorageService
    participant D as Oracle
    E->>W: pick/capture photo
    W->>T: POST /attendance/check-in (multipart, Bearer)
    T->>T: guard: role EMPLOYEE · validate MIME + size ≤5MB
    T->>D: find attendance (employee_id, work_date = today in Asia/Jakarta)
    alt already checked in
        D-->>T: existing row
        T-->>W: 409 already checked in
        W-->>E: toast error
    else no record
        T->>S: put(key = employeeId/date/uuid.jpg)
        S-->>T: storageKey
        T->>D: INSERT attendance + photo (server now(), status PRESENT|LATE)
        T-->>W: 201 { record, photoUrl }
        W-->>E: toast success + dashboard refresh
    end
```

---

## Entity–relationship diagram

<!-- Source: diagrams/04-erd.mmd -->

```mermaid
erDiagram
    POSITIONS   ||--o{ EMPLOYEES : "assigned to"
    USERS       ||--|| EMPLOYEES : "1:1 account"
    EMPLOYEES   ||--o{ ATTENDANCES : "submits"
    ATTENDANCES ||--o{ ATTENDANCE_PHOTOS : "has proof"
    USERS       ||--o{ NOTIFICATIONS : "receives"

    USERS {
        char36 id PK
        varchar2_150 email UK
        varchar2_255 password_hash
        varchar2_20 role "EMPLOYEE | HRD_ADMIN (CHECK)"
        number1 is_active
        timestamp last_login_at
        timestamp created_at
        timestamp updated_at
    }

    EMPLOYEES {
        char36 id PK
        char36 user_id FK,UK
        varchar2_120 full_name
        char36 position_id FK
        date joined_at
        varchar2_20 phone
        varchar2_20 employment_status "ACTIVE | INACTIVE (CHECK)"
        timestamp created_at
        timestamp updated_at
    }

    POSITIONS {
        char36 id PK
        varchar2_20 code UK
        varchar2_80 name
    }

    ATTENDANCES {
        char36 id PK
        char36 employee_id FK
        date work_date "UK with employee_id"
        timestamp check_in_at
        timestamp check_out_at "nullable"
        number duration_minutes "nullable"
        varchar2_10 status "PRESENT | LATE (CHECK)"
        varchar2_255 note "nullable"
        timestamp created_at
        timestamp updated_at
    }

    ATTENDANCE_PHOTOS {
        char36 id PK
        char36 attendance_id FK
        varchar2_10 kind "CHECK_IN | CHECK_OUT (CHECK)"
        varchar2_255 storage_key
        varchar2_60 mime_type
        number10 size_bytes
        timestamp uploaded_at
    }

    NOTIFICATIONS {
        char36 id PK
        char36 user_id FK
        varchar2_32 type "6 values (CHECK)"
        varchar2_120 title
        varchar2_400 body
        varchar2_1000 payload "JSON (CHECK)"
        varchar2_64 dedupe_key "UK with user_id, type"
        timestamp read_at "nullable; NULL is unread"
        timestamp created_at
    }
```

### Tables and key columns

| Table | Purpose | Key columns |
|---|---|---|
| `users` | Credentials and role; one login identity | `email` unique, `role`, `is_active` |
| `employees` | HR profile of a staff member | `user_id` unique FK, `position_id`, `employment_status` |
| `positions` | Reference data | `code` unique |
| `attendances` | One row per employee per work date | unique `(employee_id, work_date)`, `check_in_at`, `check_out_at`, `duration_minutes`, `status`, `note` |
| `attendance_photos` | Photo evidence, one row per upload | `attendance_id` FK, `kind`, `storage_key`, `mime_type`, `size_bytes` |
| `notifications` (bonus) | In-app message for one user, delivered over SSE | `user_id` FK, `type`, `dedupe_key` unique with `user_id` and `type`, `payload` JSON, `read_at` |

### Constraints and indexes

| Object | Definition | Reason |
|---|---|---|
| `uq_attendance_day` | `UNIQUE (employee_id, work_date)` | Enforces FR-T4 at the database level; makes check-in idempotent (NFR-R1) |
| `idx_attendance_employee_date` | `(employee_id, work_date DESC)` | Employee history queries |
| `idx_attendance_date` | `(work_date, status)` | HRD monitoring by date range + status |
| `idx_employee_name` | `(full_name)` | HRD search; prefix match |
| `uk_user_email` | `UNIQUE` | Login uniqueness (FR-E6) |
| `fk_employee_user` | `user_id → users.id` `ON DELETE NO ACTION` | An account cannot silently vanish (Oracle has no `RESTRICT`) |
| `fk_employee_position` | `position_id → positions.id` `ON DELETE NO ACTION` | Reference integrity |
| `fk_attendance_employee` | `→ employees.id` `ON DELETE CASCADE` | Deleting a staff record removes its history |
| `fk_photo_attendance` | `→ attendances.id` `ON DELETE CASCADE` | Photo row dies with its attendance |
| `uq_notification_dedupe` (bonus) | `UNIQUE (user_id, type, dedupe_key)` | A reminder or confirmation can never be stored twice |
| `idx_notification_user_unread` (bonus) | `(user_id, read_at, created_at DESC)` | The bell reads one user's unread rows first |

### Design notes

- **IDs:** `CHAR(36)` UUIDs generated in the application (`crypto.randomUUID()`) — no sequence coupling, safe to expose in URLs, identical on every driver.
- **Enums vs lookup tables:** `role`, `status`, `kind` are small, stable sets → `VARCHAR2` + `CHECK` constraint (Oracle has no `ENUM`); positions grow with the organisation → a real table.
- **Photos are not BLOBs.** Only `storage_key` lives in Oracle; bytes live in storage (NFR-M2, NFR-S3).
- **Two photo rows max per attendance** (one `CHECK_IN`, one `CHECK_OUT`) enforced in the service layer, not by constraint, so a future "multiple proofs" flow needs no migration.
- **UTC storage:** `check_in_at`/`check_out_at` are `TIMESTAMP` in UTC; `work_date` is the Jakarta calendar date, computed server-side (NFR-C2).
- **Soft state instead of deletes:** employees are deactivated (`employment_status`, `users.is_active`) so historical attendance stays valid.
- **`notifications` is bonus and additive:** the attendance service writes it, and it is the only table beyond the graded five. `read_at IS NULL` is the whole unread state; there is no second flag. The row is written first and pushed second, so a dropped stream loses nothing.
- **`notifications.payload` is `VARCHAR2(1000)`, not `CLOB`, with `CHECK (payload IS JSON)`:** a payload holds a few short keys (an attendance id, a status, a count), far below 1000 bytes. A `VARCHAR2` stays inline, so the driver returns a string and no LOB locator is created or read per row; the JSON check still runs in the database. A larger payload would need a migration, and that is the right moment to ask why one event carries so much.

---

## Level 0 — context diagram

<!-- Source: diagrams/05-dfd-level-0.mmd -->

```mermaid
flowchart LR
    E["Employee"]
    H["HRD Admin"]
    P((("0<br/>WFH Attendance<br/>& Monitoring System")))

    E -->|"credentials, check-in intent + photo, date filters"| P
    P -->|"dashboard status, attendance receipt, own history, errors"| E

    H -->|"credentials, employee data, filter criteria"| P
    P -->|"employee list/detail, attendance report, photo proof, daily summary"| H
```

## Level 1 — main processes and data stores

<!-- Source: diagrams/06-dfd-level-1.mmd -->

```mermaid
flowchart TD
    E["Employee"]
    H["HRD Admin"]

    P1(("1.0<br/>Authenticate<br/>& authorise"))
    P2(("2.0<br/>Manage employee<br/>master data"))
    P3(("3.0<br/>Record WFH<br/>attendance"))
    P4(("4.0<br/>Monitor<br/>attendance"))
    P5(("5.0<br/>Serve photo<br/>proof"))

    D1[("D1 · users")]
    D2[("D2 · employees<br/>positions")]
    D3[("D3 · attendances<br/>attendance_photos")]
    D4[("D4 · photo storage")]

    E -->|"email + password"| P1
    H -->|"email + password"| P1
    P1 -->|"token + role"| E
    P1 -->|"token + role"| H
    P1 <-->|"verify hash, is_active"| D1

    H -->|"create / update employee"| P2
    P2 -->|"employees, positions"| H
    P2 <-->|"read/write"| D2
    P2 -->|"new account"| D1

    E -->|"check-in / check-out + photo"| P3
    P3 -->|"receipt, today status"| E
    P3 -->|"insert attendance + photo row"| D3
    P3 -->|"store bytes"| D4
    P3 -->|"read employee context"| D2

    H -->|"date range, employee, status"| P4
    P4 -->|"table, summary"| H
    P4 -->|"read"| D3
    P4 -->|"read employees"| D2

    P4 -->|"photo id"| P5
    P5 -->|"read"| D3
    P5 -->|"stream bytes"| D4
    P5 -->|"image"| E
    P5 -->|"image"| H
```

### Process catalogue

| Process | Input | Output | Rules |
|---|---|---|---|
| 1.0 Authenticate & authorise | credentials, bearer token | JWT, role, 401/403 | Generic 401; inactive → 403; throttle 5/15 min; every downstream call re-validates the token |
| 2.0 Manage employee master data | employee form payload | created/updated employee + account | Unique email; position must exist; HRD role only |
| 3.0 Record WFH attendance | photo + action (check-in/out) | attendance record | Server clock only; one record per work date; 409 on duplicate; `LATE` after 09:00; check-out requires check-in |
| 4.0 Monitor attendance | filters | paginated rows + summary | Read-only for HRD; no write route exists; pagination ≤ 100 per page |
| 5.0 Serve photo proof | photo id + requester identity | image stream | Owner or HRD only; no directory listing; `Cache-Control: private` |

### Data dictionary (flows)

| Flow | Payload | Validation |
|---|---|---|
| credentials | `{ identifier, password }` | identifier = email, password ≥ 8 |
| check-in request | multipart: `photo`, optional `note` | MIME jpeg/png, ≤ 5 MB, magic-byte check |
| attendance record | `{ id, employeeId, workDate, checkInAt, checkOutAt, status, durationMinutes, photoUrl }` | server-generated |
| monitoring filter | `{ from, to, employeeId?, status?, page, pageSize }` | `from ≤ to`, range ≤ 366 days |
| daily summary | `{ date, present, late, notCheckedIn, totalActiveEmployees }` | server-computed |

---

## Use case diagram

<!-- Source: diagrams/07-use-case.mmd -->

```mermaid
flowchart LR
    EMP(["Employee"])
    HRD(["HRD Admin"])

    subgraph SYS["WFH Attendance & Monitoring System"]
        UC01(("UC-01<br/>Login"))
        UC02(("UC-02<br/>Logout"))
        UC03(("UC-03<br/>View own dashboard"))
        UC04(("UC-04<br/>Check in with photo"))
        UC05(("UC-05<br/>Check out"))
        UC06(("UC-06<br/>View own attendance history"))
        UC15(("UC-15<br/>Upload photo proof"))
        UC16(("UC-16<br/>Validate attendance rules"))

        UC07(("UC-07<br/>List / search employees"))
        UC08(("UC-08<br/>Create employee"))
        UC09(("UC-09<br/>Update employee"))
        UC10(("UC-10<br/>View employee detail"))
        UC11(("UC-11<br/>Deactivate employee"))
        UC17(("UC-17<br/>Provision user account"))

        UC12(("UC-12<br/>Monitor attendance (filter)"))
        UC13(("UC-13<br/>View attendance record"))
        UC14(("UC-14<br/>View daily summary"))
    end

    EMP --- UC01
    EMP --- UC03
    EMP --- UC04
    EMP --- UC05
    EMP --- UC06
    HRD --- UC01
    HRD --- UC07
    HRD --- UC08
    HRD --- UC09
    HRD --- UC10
    HRD --- UC11
    HRD --- UC12
    HRD --- UC13
    HRD --- UC14

    UC04 -.->|"«include»"| UC15
    UC04 -.->|"«include»"| UC16
    UC05 -.->|"«include»"| UC16
    UC08 -.->|"«include»"| UC17
    UC03 -.->|"«extend»"| UC04
    UC12 -.->|"«include»"| UC13
```

> The system boundary is shown with a subgraph; external actors (Employee, HRD Admin) sit outside it. `«include»` = always executed; `«extend»` = optional extension.

### Use case catalogue

| ID | Use case | Actor | Precondition | Main flow | Postcondition | FR |
|---|---|---|---|---|---|---|
| UC-01 | Login | Both | Account active | Enter login → system validates → returns token + role → route to role home | Authenticated session | FR-A1–A5 |
| UC-02 | Logout | Both | Logged in | Click logout → token cleared → redirect to login | Session ended | FR-A7 |
| UC-03 | View own dashboard | Employee | Logged in | Open dashboard → today's status card, weekly recap | — | FR-T1 |
| UC-04 | Check in with photo | Employee | Logged in, no record today | Capture/select photo → submit → system stamps server time + status → confirm | Attendance row created | FR-T2–T5 |
| UC-05 | Check out | Employee | Checked in today, not checked out | Submit optional photo → system stores time → shows duration | Record completed | FR-T6 |
| UC-06 | View own attendance history | Employee | Logged in | Pick date range → table of own records → open photo | — | FR-T7, T8 |
| UC-07 | List/search employees | HRD | Logged in as HRD | Enter search/filters → paginated table | — | FR-E1 |
| UC-08 | Create employee | HRD | Logged in as HRD, position exists | Fill form → validate → create employee + account → credentials shown | Employee active | FR-E2, E6 |
| UC-09 | Update employee | HRD | Employee exists | Edit form → save → list/detail refreshed | Data updated | FR-E3 |
| UC-10 | View employee detail | HRD | Employee exists | Open row → profile + attendance summary | — | FR-E4 |
| UC-11 | Deactivate employee | HRD | Employee active | Confirm dialog → set inactive → future logins refused | Login blocked, history kept | FR-E5 |
| UC-12 | Monitor attendance | HRD | Logged in as HRD | Set date range/employee/status → paginated list + summary | — | FR-M1, M3 |
| UC-13 | View attendance record | HRD | Record exists | Open record → times, duration, status, photo proof | — | FR-M2 |
| UC-14 | View daily summary | HRD | Logged in as HRD | Pick a date → present / late / not-checked-in counts | — | FR-M3 |
| UC-15 | Upload photo proof | System | Photo chosen | Validate MIME/size → store bytes → persist key | File stored | FR-T2, T8 |
| UC-16 | Validate attendance rules | System | Action requested | Check existing record, check-in state, late threshold | Allow or 409/400 | FR-T4–T6 |
| UC-17 | Provision user account | System | Employee created | Create `users` row, bcrypt temp password, role EMPLOYEE | Account ready | FR-E2 |

### Actor–goal scope

| Actor | In one sentence |
|---|---|
| Employee | "I prove I am working from home today, and can show my record." |
| HRD Admin | "I keep employee data current and see who actually checked in." |

---

## End-to-end user flows

<!-- Source: diagrams/08-user-flow.mmd -->

```mermaid
flowchart TD
    START(["Open app"]) --> AUTH{"Valid token?"}
    AUTH -->|"no"| LOGIN["Login screen<br/>email + password"]
    AUTH -->|"yes"| ROLE{"Role?"}

    LOGIN --> CRED{"Credentials valid?"}
    CRED -->|"no (401)"| LOGIN
    CRED -->|"inactive (403)"| DISABLED["Account disabled message"]
    CRED -->|"yes"| ROLE

    ROLE -->|"EMPLOYEE"| DASH["Employee dashboard<br/>today card + recent records"]
    ROLE -->|"HRD_ADMIN"| MON["Monitoring dashboard"]

    DASH --> TODAY{"Today's record?"}
    TODAY -->|"none"| CHECKIN["Check-in screen<br/>PhotoCapture + notes"]
    TODAY -->|"checked in"| CHECKOUT["Check-out card<br/>optional photo"]
    TODAY -->|"completed"| DONE["Completed state<br/>times + duration"]

    CHECKIN --> UPLOAD{"Photo valid<br/>jpeg/png ≤ 5MB?"}
    UPLOAD -->|"no"| CHECKIN
    UPLOAD -->|"yes"| SUBMIT["POST /attendance/check-in"]
    SUBMIT --> DUP{"Already checked in?"}
    DUP -->|"yes (409)"| REFRESH["Refresh today card + toast"]
    DUP -->|"no (201)"| OK["Success toast + today card updated"]

    CHECKOUT --> CO["POST /attendance/check-out"]
    CO --> DONE

    DASH --> HIST["My attendance history"]
    HIST --> RANGE["Pick date range"]
    RANGE --> TABLE["Table of own records"]
    TABLE --> PHOTO["Open photo proof"]

    MON --> ME{"Which screen?"}
    ME -->|"employees"| EMPL["Employee list<br/>search · filter · paginate"]
    ME -->|"attendance"| ATT["Attendance table<br/>date range · employee · status"]
    ME -->|"summary"| SUM["Daily summary<br/>present · late · missing"]

    EMPL --> EMPFORM["Create / edit employee form"]
    EMPFORM --> VALID{"Server validation ok?"}
    VALID -->|"no (422)"| EMPFORM
    VALID -->|"yes"| EMPL
    EMPL --> EMPDET["Employee detail + attendance summary"]
    EMPDET --> DEACT{"Deactivate?"}
    DEACT -->|"confirm"| EMPL

    ATT --> ATTROW["Attendance record detail<br/>times · duration · photo proof"]
    ROLE -->|"wrong role route"| FORBID["403 page"]
    AUTH -->|"token expired"| LOGIN
```

### Steps and branches

| # | Screen | Action | Happy path | Error branch |
|---|---|---|---|---|
| 1 | Login | Submit credentials | Token stored, redirect by role | 401 inline error · 403 disabled · 429 throttled |
| 2 | Dashboard (employee) | Read today card | Status + times shown | Empty state "belum absen" |
| 3 | Check-in | Capture/pick photo, submit | 201, toast, card updates to checked-in | 409 duplicate → refresh · 413 too large · 415 wrong type · network retry |
| 4 | Check-out | Optional photo, submit | Record completed, duration shown | 400 not checked in · 409 already checked out |
| 5 | History | Filter by date range | Own rows, thumbnails | Empty state; range > 366 days rejected |
| 6 | Employee list (HRD) | Search/filter/paginate | Table with total count | Empty state, retry on error |
| 7 | Employee form | Create/update | Toast + list refresh | 422 field errors inline; unique conflict highlighted |
| 8 | Attendance monitoring | Filter | Table + summary tiles | Empty state; no write controls exist |
| 9 | Record detail | Open row | Times, duration, photo | Photo 404 → placeholder |
| 10 | Any route | Navigate cross-role | — | 403 page with "back to my dashboard" |

### Navigation map

| Role | Routes |
|---|---|
| Public | `/login` |
| Employee | `/`, `/attendance/check-in`, `/attendance/history` |
| HRD Admin | `/admin/monitoring`, `/admin/monitoring/:id`, `/admin/employees`, `/admin/employees/new`, `/admin/employees/:id` |
| Both | `/403`, `/404` |

---

## Class diagram

<!-- Source: diagrams/09-class-diagram.mmd -->

```mermaid
classDiagram
    class User {
        +UUID id
        +string email
        +string passwordHash
        +Role role
        +bool isActive
        +DateTime lastLoginAt
        +verifyPassword(raw) bool
    }

    class Employee {
        +UUID id
        +UUID userId
        +string fullName
        +UUID positionId
        +Date joinedAt
        +string phone
        +EmploymentStatus status
        +fullNameWithPosition() string
    }

    class Position {
        +UUID id
        +string code
        +string name
    }

    class Attendance {
        +UUID id
        +UUID employeeId
        +Date workDate
        +DateTime checkInAt
        +DateTime checkOutAt
        +AttendanceStatus status
        +string note
        +isCompleted() bool
        +durationMinutes() int
    }

    class AttendancePhoto {
        +UUID id
        +UUID attendanceId
        +PhotoKind kind
        +string storageKey
        +string mimeType
        +int sizeBytes
        +DateTime uploadedAt
    }

    class AuthService {
        +login(LoginDto dto) AuthResult
        +me(userId) ProfileDto
    }
    class AuthController {
        +login(dto)
        +me()
    }
    class EmployeesService {
        +findAll(filter) Page
        +create(CreateEmployeeDto dto) Employee
        +update(id, dto) Employee
        +findOne(id) EmployeeDetail
        +deactivate(id) void
    }
    class AttendanceService {
        +getToday(employeeId) TodayDto
        +checkIn(employeeId, file, now) Attendance
        +checkOut(employeeId, file, now) Attendance
        +findMine(employeeId, filter) Page
    }
    class MonitoringService {
        +findAll(filter) Page
        +findOne(id) AttendanceDetail
        +dailySummary(date) SummaryDto
    }
    class StorageService {
        +save(employeeId, workDate, file) SavedFile
        +resolveKey(key) string
        +remove(key) void
    }

    class JwtAuthGuard {
        +canActivate(ctx) bool
    }
    class RolesGuard {
        +canActivate(ctx) bool
    }

    User "1" -- "1" Employee : profile
    Employee "1" -- "0..*" Attendance : submits
    Attendance "1" -- "0..2" AttendancePhoto : proof
    Position "1" -- "0..*" Employee

    AuthController ..> AuthService
    AuthService ..> User
    EmployeesService ..> Employee
    AttendanceService ..> Attendance
    AttendanceService ..> StorageService
    MonitoringService ..> Attendance
    JwtAuthGuard ..> User
    RolesGuard ..> User
```

### Layer map

| Layer | Classes | Notes |
|---|---|---|
| Entities (TypeORM) | `User`, `Employee`, `Position`, `Attendance`, `AttendancePhoto` | One class per table; relations declared with decorators |
| Controllers | `AuthController`, `EmployeesController`, `AttendanceController`, `MonitoringController`, `PhotoController` | Thin: validate DTO → call service → map to response DTO |
| Services | `AuthService`, `EmployeesService`, `AttendanceService`, `MonitoringService` | Hold the rules: uniqueness, one-per-day, late threshold, duration |
| Guards / interceptors | `JwtAuthGuard`, `RolesGuard`, `AllExceptionsFilter` | Shared in `libs/common` |
| Storage | `StorageService` | One local-disk implementation; the volume is mounted at `/app/uploads` |
| DTOs | `LoginDto`, `CreateEmployeeDto`, `UpdateEmployeeDto`, `EmployeeFilterDto`, `MonitoringFilterDto`, `CheckInDto` | `class-validator` + `Swagger` metadata; the SPA reads the generated contract |

### Rule placement (where each requirement lives)

| Rule | Class / method |
|---|---|
| Credential check + JWT issue | `AuthService.login` |
| Role enforcement | `RolesGuard.canActivate` |
| Unique email | `EmployeesService.create/update` (+ DB constraint) |
| Employee + account creation | `EmployeesService.create` → `UsersService.createAccount` |
| One attendance per day | `AttendanceService.checkIn` (+ `uq_attendance_day`) |
| Check-in window | `AttendanceService.checkIn` using `checkInWindow()` in Asia/Jakarta: open from `CHECK_IN_OPEN` to `WORK_START` (08:00-09:00), else `409` |
| Duration | `AttendanceService.checkOut` sets `duration_minutes` from server timestamps in the same `UPDATE` that sets `check_out_at` (never recomputed from client input) |
| Photo validation + storage | `AttendanceService` → `StorageService.put` |
| Read-only HRD | No write method on `MonitoringService`; `RolesGuard('HRD_ADMIN')` on GET routes |

---

## Attendance record lifecycle

<!-- Source: diagrams/10-state-attendance.mmd -->

```mermaid
stateDiagram-v2
    [*] --> NoRecord : employee starts the work day

    NoRecord --> CheckedInOnTime : checkIn(photo)<br/>[server time ≤ 09:00 Asia/Jakarta]
    NoRecord --> CheckedInLate : checkIn(photo)<br/>[server time > 09:00]

    CheckedInOnTime --> CheckedInOnTime : checkIn() again<br/>[same work_date] / 409
    CheckedInLate --> CheckedInLate : checkIn() again<br/>[same work_date] / 409

    CheckedInOnTime --> Completed : checkOut(photo?)<br/>[set check_out_at, duration]
    CheckedInLate --> Completed : checkOut(photo?)<br/>[set check_out_at, duration]

    Completed --> Completed : any write / 409 record closed

    NoRecord --> NoRecord : checkOut() / 400 not checked in

    Completed --> [*] : work_date rolls over
```

| State | DB representation | Allowed actions |
|---|---|---|
| `NoRecord` | no row for `(employee_id, work_date)` | `checkIn` |
| `CheckedInOnTime` | row, `status = PRESENT`, `check_out_at IS NULL` | `checkOut`, duplicate `checkIn` → 409 |
| `CheckedInLate` | row, `status = LATE`, `check_out_at IS NULL` | `checkOut`, duplicate `checkIn` → 409 |
| `Completed` | row, `check_out_at IS NOT NULL` | read only |

### Transition table

| From | Event | Guard | To | Response |
|---|---|---|---|---|
| NoRecord | `checkIn(photo)` | valid photo, no row today | CheckedInOnTime | 201 |
| NoRecord | `checkIn(photo)` | `now > 09:00` | CheckedInLate | 201 |
| NoRecord | `checkOut()` | — | NoRecord | 400 "belum absen masuk" |
| CheckedIn* | `checkIn(photo)` | row exists | unchanged | 409 |
| CheckedIn* | `checkOut(photo?)` | row exists, not closed | Completed | 200 |
| Completed | `checkOut()` | closed | Completed | 409 |
| Completed | `checkIn()` | closed | Completed | 409 |

> [!NOTE]
> `status` stores `PRESENT`/`LATE` only; "completed" is derived from `check_out_at`, so there is no redundant third value to keep in sync.

## Employee account lifecycle (HRD-controlled)

<!-- Source: diagrams/11-state-employee-account.mmd -->

```mermaid
stateDiagram-v2
    [*] --> Active : HRD creates employee<br/>user + temp password
    Active --> Active : HRD updates profile
    Active --> Inactive : HRD deactivates<br/>[confirm dialog]
    Inactive --> Active : HRD reactivates
    Inactive --> [*] : login attempt refused (403)
```

| State | `users.is_active` | `employees.employment_status` | Login | Attendance history |
|---|---|---|---|---|
| Active | 1 | ACTIVE | allowed | visible |
| Inactive | 0 | INACTIVE | 403 | preserved, read-only |

## Session state (client)

<!-- Source: diagrams/12-state-session.mmd -->

```mermaid
stateDiagram-v2
    [*] --> Anonymous
    Anonymous --> Authenticated : login 200 (token stored)
    Authenticated --> Authenticated : API call 200 (token still valid)
    Authenticated --> Anonymous : logout / 401 / token expired
    Authenticated --> Forbidden : route requires other role
    Forbidden --> Authenticated : navigate to own home
```

---

## Risks

| ID | Risk | Impact | Mitigation |
|---|---|---|---|
| R1 | Oracle-specific behaviour (no `ENUM`, no `ON DELETE RESTRICT`, `VARCHAR2` semantics) breaks a MySQL-shaped migration | Rework mid-build | App-generated UUIDs, `VARCHAR2` + `CHECK` instead of `ENUM`, `NO ACTION` instead of `RESTRICT`; migrations verified against the Oracle Free container on Day 1 |
| R2 | "Microservices" judged as too coarse (2 services, 1 DB) | Perception of a missed objective | Document the boundary and the shared-contract library; keep transactions inside one service only |
| R3 | Photo storage grows unbounded | Disk exhaustion in the demo | Size cap 5 MB, random keys, cleanup job noted as out of scope |
| R4 | Timezone bug flips the work date near midnight | Duplicate or missing attendance | Store UTC, derive `work_date` in Asia/Jakarta once, unit-test with 23:59 / 00:01 cases |
| R5 | Hand-built components cost more time than a UI kit | Schedule slip | Build only the 7 listed components; reuse everywhere |
| R6 | HRD accidentally able to write attendance | Fails a stated requirement | No write route exists; 403 test in EPIC 7 |
| R7 | Demo data looks unrealistic | Weak presentation | Seed 5 employees × 2 weeks, including a late and a missing day |

## Assumptions to confirm

1. Oracle Database 23ai Free in Docker (not MySQL).
2. One React SPA with two role experiences (not two separate apps).
3. Check-out is in scope.
4. Photos on local disk behind an interface (not S3/MinIO now).
5. Work start 09:00 Asia/Jakarta, configurable by env.
6. UI copy in Bahasa Indonesia, code and identifiers in English.
7. Employees do not self-register; HRD creates accounts.

## Open questions

| # | Question | Default if unanswered |
|---|---|---|
| Q1 | Oracle or MySQL? | Oracle Database (decided) |
| Q2 | One SPA or two frontends? | One SPA |
| Q3 | Check-out required or check-in only? | Check-out included |
| Q4 | Photo storage target? | Local disk behind `StorageService` |
| Q5 | Any reporting/export expected? | Out of scope |

## Next steps (after sign-off on these diagrams)

1. Freeze the ERD and generate TypeORM entities + first migration.
2. Scaffold the monorepo, docker-compose and Swagger from the Architecture section.
3. Implement EPIC 2 → EPIC 5 in the order of the backlog.
4. Add the traceability check from Requirements to the README before delivery.
