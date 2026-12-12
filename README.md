# FlexiAttend

WFH attendance for a small company. An employee checks in with a photo, checks
out later, and reads their own history. HRD reads every record and the daily
totals, and cannot change anything.

Two roles, one React app, two NestJS services, one Oracle database. One command
starts the stack.

- Verified objectives and demo path: [docs/verification.md](docs/verification.md)
- Screens of both roles: [docs/screenshots](docs/screenshots)
- API contract: <http://localhost:8080/api/docs>
- System design: [docs/system-design.md](docs/system-design.md)

## Stack and why

| Layer | Choice | Why |
|---|---|---|
| Database | Oracle 26ai Free | The statement prefers Oracle. The schema uses tables, foreign keys and CHECK constraints, applied by SQL migrations. |
| Backend | NestJS 12 + TypeScript, monorepo | Mandated stack. One shared library holds the guards, the error envelope and the clock. |
| Services | `auth-employee` (login + employee data), `attendance` (attendance + monitoring) | A real service split: separate apps, separate databases reads, one public gateway. |
| Frontend | React 19 + Vite + TypeScript + Mantine 8 | Mandated React. The shared components live in `src/components`; the pages use them. |
| Gateway | nginx on port 8080 | One origin for the browser. `/api/*` is routed by path, so no screen holds a host name. |

## Quickstart

Needs Docker Desktop (Linux containers, 4 GB RAM or more) and pnpm 10.
Oracle needs about one minute to start, and its image is about 2.7 GB.

**1. Environment file**

```bash
cp .env.example .env
```

The defaults work. Change `JWT_SECRET` before you share the stack.

**2. Start the stack**

```bash
docker compose up -d
```

Wait until `docker compose ps` shows `db`, `auth`, `attendance` and `web` as
`healthy`. Follow the boot with `docker compose logs -f db` if the first run
feels slow; that is the Oracle warm-up, not a hang.

**3. Create the schema and the demo data**

```bash
cd flexi-attend-backend
pnpm install
pnpm migration:run
pnpm seed
```

`migration:run` applies the SQL files, the position reference data and a check
of the five tables. `seed` fills one HRD admin, five employees across the five
positions, and ten weekdays of attendance with late, open and missing days. It
clears the four demo tables first, so it is safe to run again.

The seed writes its proof images to `flexi-attend-backend/uploads/seed` on the
host. Copy them into the photo volume so every seeded proof opens:

```bash
docker cp flexi-attend-backend/uploads/seed/. flexiattend-attendance:/app/uploads/seed
```

**4. Start the web app**

The compose gateway serves the API only. Start the React app on its dev server,
pointed at the gateway:

```bash
cd FlexiAttend-frontend
pnpm install
VITE_AUTH_URL=http://127.0.0.1:8080 VITE_ATTENDANCE_URL=http://127.0.0.1:8080 pnpm dev
```

| What | Address |
|---|---|
| App | <http://localhost:5173> |
| Auth service health | <http://localhost:8080/health> |
| Attendance service health | <http://localhost:8080/health/attendance> |
| API | <http://localhost:8080/api> |
| Swagger | <http://localhost:8080/api/docs> |

Demo accounts, all with the password `Rahasia#2026`:

| Role | Email |
|---|---|
| HRD admin | `hrd@dexa.co.id` |
| Employee | `budi@dexa.co.id` |
| Employee | `siti.aminah@dexa.co.id` |
| Employee | `andi.wijaya@dexa.co.id` |
| Employee | `dewi.lestari@dexa.co.id` |
| Employee | `rizky.pratama@dexa.co.id` |

The seed prints the same list at the end of its run. These are demo accounts on
a local test database only.

**5. Stop**

```bash
docker compose down       # keep the database volume
docker compose down -v    # delete the volume; the next start is empty
```

## Environment keys

| Key | Default | Meaning |
|---|---|---|
| `WEB_PORT` | `8080` | The only published port. |
| `PORT_AUTH`, `PORT_ATTENDANCE` | `3001`, `3002` | Internal ports; not reachable from the host. |
| `DB_HOST` | `db` | `localhost` when an app runs on the host. |
| `DB_PORT`, `DB_SERVICE_NAME` | `1521`, `FREEPDB1` | Oracle listener and pluggable database. |
| `DB_USER`, `DB_PASSWORD` | `dexa`, `DexaPass2026` | Schema owner created by `docker/oracle/setup`. |
| `JWT_SECRET`, `JWT_EXPIRES_IN` | placeholder, `8h` | Shared by both services; change the secret. |
| `CHECK_IN_OPEN` | `08:00` | Check-in opens at this Jakarta time. Earlier `POST /attendance/check-in` answers `409`. |
| `WORK_START` | `09:00` | The shift starts here. It also closes check-in. |
| `WORK_END` | `17:00` | Check-out is refused before this time. |
| `SSE_HEARTBEAT_MS` | `25000` | Idle keep-alive on the notification stream. |
| `SSE_TICKET_TTL_SECONDS` | `60` | Life of a single-use stream ticket. |
| `APP_TIMEZONE` | `Asia/Jakarta` | The calendar day of a work date. |
| `UPLOAD_DIR`, `MAX_UPLOAD_BYTES` | `./uploads`, `5242880` | Photo directory and the 5 MB limit. |
| `STORAGE_DRIVER` | `local` | Only the local disk is implemented. |
| `API_BASE_URL`, `CORS_ORIGIN` | `http://localhost:8080/api`, `http://localhost:5173` | Host-only runs. |

## Architecture

Source: [docs/diagrams/01-system-architecture.mmd](docs/diagrams/01-system-architecture.mmd)

```mermaid
flowchart TB
    SPA["React SPA (Vite + TS)<br/>Mantine · React Router"]
    NGX["Nginx gateway :8080<br/>static build + /api/* routed by prefix"]
    AC["AuthController<br/>POST /auth/login · POST /auth/logout<br/>GET /auth/me"]
    EC["EmployeesController<br/>GET/POST /employees<br/>GET/PUT/DELETE /employees/:id<br/>GET /positions"]
    TC["AttendanceController<br/>check-in · check-out<br/>today · me · photos"]
    MC["MonitoringController<br/>GET /attendance · /attendance/:id<br/>GET /attendance/summary (HRD)"]
    DB[("Oracle Database<br/>users · employees · attendances")]
    FS[("Photo volume<br/>/app/uploads")]

    SPA -->|"Bearer token"| NGX
    NGX --> AC
    NGX --> EC
    NGX --> TC
    NGX --> MC
    AC --> DB
    EC --> DB
    TC --> DB
    MC --> DB
    TC --> FS
```

Only `web` publishes a port. Path prefixes decide the service:
`/api/auth`, `/api/employees`, `/api/positions`, `/api/docs` go to the auth app;
`/api/attendance` goes to the attendance app. The SPA never learns that there
are two programs.

## Data model

Source: [docs/diagrams/04-erd.mmd](docs/diagrams/04-erd.mmd)

Five tables, all with `CHAR(36)` UUID keys generated by the application:

- `POSITIONS` - code and name, seeded, read-only.
- `USERS` - email, bcrypt hash, role, active flag.
- `EMPLOYEES` - one row per user, name, position, join date, employment status.
- `ATTENDANCES` - one row per employee per work date, with times, duration,
  status and an optional note. A unique key on `(EMPLOYEEID, WORKDATE)` makes a
  second check-in a conflict.
- `ATTENDANCE_PHOTOS` - kind, storage key, MIME type and size. The bytes live on
  the volume, not in the database.

`WORKDATE` is an Oracle `DATE` at midnight of the Jakarta day. The check-in
instant is a separate UTC timestamp, so a record never drifts into another day.

## API

Full contract, status codes and error examples:
[docs/api-endpoints.md](docs/api-endpoints.md). Live Swagger:
<http://localhost:8080/api/docs>. Postman collections:
[docs/postman](docs/postman) (generated, never hand-edited).

| Service | Routes |
|---|---|
| auth-employee | `POST /api/auth/login`, `POST /api/auth/logout`, `GET /api/auth/me`, `GET/POST /api/employees`, `GET/PUT/DELETE /api/employees/:id`, `GET /api/positions` |
| attendance | `GET /api/attendance/today`, `GET /api/attendance/me`, `POST /api/attendance/check-in`, `POST /api/attendance/check-out`, `GET /api/attendance/:id/photos/:kind`, `GET /api/attendance`, `GET /api/attendance/summary`, `GET /api/attendance/:id` |

Every error is one shape: `{ statusCode, error, message[], path, timestamp }`,
with `message` always an array in Bahasa Indonesia. Ids are UUIDs; a malformed
id is `400`, an unknown one is `404`.

Regenerate the contract, the SPA types and the collections:

```bash
curl -s http://localhost:8080/api/docs-json -o docs/openapi.auth.json
docker exec flexiattend-attendance node -e \
  "fetch('http://127.0.0.1:3002/api/docs-json').then(r=>r.text()).then(t=>process.stdout.write(t))" \
  > docs/openapi.attendance.json
cd FlexiAttend-frontend && pnpm gen:api
cd ../flexi-attend-backend && pnpm docs:postman
```

## Decisions

- **Oracle, not MySQL.** The statement prefers Oracle. The schema is applied by
  SQL migrations, so the design is reviewable without a running GUI.
- **Ids made by the application.** UUID v4 strings are generated in the service
  before insert. This keeps tests independent of sequences and lets a photo
  filename exist before its row.
- **CHECK constraints, not lookup tables, for fixed sets.** Role, employment
  status, attendance status and photo kind are a small closed set. A lookup
  table for four values adds a join and no safety.
- **Deactivation, not deletion.** `DELETE /api/employees/:id` sets the login and
  the profile to inactive. The attendance history stays readable.
- **Photos on a volume, metadata in the database.** The row holds the key, the
  type and the size; bytes never enter Oracle. A missing file answers `404`, not
  a crash.
- **Two services, one shared library.** `libs/common` holds the guards, the
  error filter, the Jakarta clock and the app bootstrap, so both apps agree on
  auth and errors.
- **Work date separate from the instant.** Filters and the unique key use
  `WORKDATE`; times are UTC. A check-in at 06:00 Jakarta belongs to that day.
- **Raw `TO_DATE` binds for dates.** A JavaScript `Date` bound to an Oracle
  `DATE` shifted the calendar day in the live test, so date filters bind the
  `YYYY-MM-DD` string.
- **One public origin.** The SPA calls `/api`; nginx routes by prefix. A screen
  never holds a host name.

## Assumptions and limits

- Weekends and holidays are not special. A Saturday with no row counts as "not
  checked in" in the daily summary.
- Check-in works only from `CHECK_IN_OPEN` to `WORK_START` (08:00-09:00
  Jakarta). The server refuses a request outside the window with `409` and
  stores nothing. The form follows the same clock.
- Check-out opens at `WORK_END` (17:00 Jakarta). The rule is time-based, not a
  test switch.
- The daily summary counts only `ACTIVE` employees. A deactivated person is
  outside the denominator.
- Photos are JPEG or PNG, at most 5 MB, checked by declared type, magic bytes
  and size on the server.
- The seed writes proof images to the host folder. Run the `docker cp` step in
the quickstart, or the seeded proofs answer `404`.

## Out of scope

Of the bonus epic in [docs/bonus-features.md](docs/bonus-features.md), four
stories are built: US-8.1 (the `notifications` table and its four read routes),
US-8.2 (the single-use ticket and the server-sent event stream), US-8.4 (the
`/api/attendance/tracker` read) and US-8.5 (the month grid and the KPI tiles).
The cron reminders and the HRD digest (US-8.3) and the dedicated demo and test
story (US-8.6) are not built. `NOTIFY_ENABLED` is not implemented, because
nothing is scheduled yet.

## Known issues

- The HRD table and the daily summary read the same data, but the tiles describe
  the "sampai" date while the table shows the whole range. On a range wider than
  one day the two can show different totals by design.
- A write verb on `/api/attendance` returns `404` because no route exists. The
  role guard only runs on an existing route, so `403` is not the answer. The
  refusal is still immediate and the record cannot change.
- `/api/docs` is routed to the auth service, so the attendance contract is read
  from inside its container (see the regenerate commands above).
- The attendance rule tests and the end-to-end flow of EPIC 7 are not written
  yet; the auth and employee suites exist.

## Tests

```bash
cd flexi-attend-backend && pnpm test
cd ../FlexiAttend-frontend && pnpm test
```

## Repository layout

```
.
|-- docker-compose.yml          the whole stack
|-- .env.example                every key the stack reads
|-- docker/nginx/default.conf   gateway routing
|-- docker/oracle/setup/        tablespace and schema owner
|-- flexi-attend-backend/       apps/auth-employee, apps/attendance, libs/common
|-- FlexiAttend-frontend/       SPA
`-- docs/                       API, design, verification, screenshots
```
