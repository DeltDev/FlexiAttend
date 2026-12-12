# Verification

Every statement objective, the artifact that proves it, and the one action that
shows it. Times are from a local Docker run on 12 December 2026.

## The six objectives

| Objective | What proves it | One action (under a minute) |
|---|---|---|
| Schema design | 5 tables with foreign keys, CHECK constraints and a unique `(EMPLOYEEID, WORKDATE)`; ERD source in [diagrams/04-erd.mmd](diagrams/04-erd.mmd) | Open `sqlplus -s dexa/DexaPass2026@//localhost:1521/FREEPDB1` in the db container and run `SELECT table_name FROM user_tables;` - five rows |
| Full CRUD | Employee list, create, edit and deactivate; `GET/POST/PUT/DELETE /api/employees` in Swagger and in the Postman collection | Log in as HRD, open Employees, create one, edit the phone, deactivate it. The list and the detail both change. Walked during the EPIC 3 live test. |
| Service split | Two Nest apps (`auth-employee`, `attendance`), two containers, one nginx gateway; `/health` reads each app on one port | `docker compose ps`, then `curl -s -o /dev/null -w "%{http_code}\n" localhost:8080/health localhost:8080/health/attendance` gives `200` twice in about 0.4 s each |
| React | SPA on React 19 + Vite + TypeScript with React Router; role-gated routes | Open <http://localhost:8080>. The app is a single-page React build; `FlexiAttend-frontend/src/pages` holds one file per screen. |
| Custom components | `DataTable`, `StatusBadge`, `PhotoCapture`, `PhotoPreview`, `PageHeader`, `EmptyState`, `ConfirmDialog` in `src/components`, each used on a screen | `ls FlexiAttend-frontend/src/components`; each name also appears in a page under `src/pages`. |
| API integration | One axios client with token and error interceptors, one `/api` origin, generated OpenAPI types | The UI reads live data on every screen; `GET /api/employees` as HRD answers `200` in about 0.08 s, `GET /api/attendance` in about 0.55 s |

## Measured on 12 December 2026

| Check | Result |
|---|---|
| `GET /health` (auth) | `200`, 0.38 s |
| `GET /health/attendance` | `200`, 0.39 s |
| `GET /api/employees?page=1&limit=20` as HRD | `200`, 0.08 s |
| `GET /api/attendance?from=2026-12-01&to=2026-12-12` as HRD | `200`, 0.55 s |
| `GET /api/attendance/summary?date=2026-12-12` as HRD | `200`, 0.05 s |
| `GET /api/attendance/:id` as HRD | `200`, 0.04 s |
| `POST /api/attendance/check-in` at 06:40 Jakarta | `409`, "Check-in baru dibuka pukul 08:00 WIB"; no file, no row |
| `POST /api/attendance/check-in` at 08:55 in the window | `201`; row `PRESENT`, one photo of 30,095 bytes on disk and `200` from the photo route |
| `POST /api/attendance/check-in` at 09:01 | `409`, "Check-in sudah ditutup pukul 09:00 WIB"; no new file |
| `POST /api/attendance` as HRD | `404`, 0.03 s |
| `PUT /api/attendance/:id` as HRD | `404`, 0.03 s |
| `GET /api/attendance` with an employee token | `403` |

## Demo path

Run this after the quickstart. It takes about two minutes.

1. Open the app on its dev server (see the README) and sign in as
   `budi@dexa.co.id` (password in the README). The Today page says "Belum
   check-in".
2. Before 08:00 the card shows "Check-in baru dibuka pukul 08:00 WIB". Pick a
   photo with "Pilih foto" or "Buka kamera", then press "Check-in". The form
   only appears between 08:00 and 09:00 Jakarta. The card switches to the
   checked-in state and shows the time.
3. Open "My history". Today's row has a "Masuk" button. Open it to see the
   photo proof.
4. Sign out, sign in as `hrd@dexa.co.id`, open Monitoring with the range
   `2026-12-01` to today. Today's row is there with the employee name and
   position.
5. Press "Detail" on that row. The times, the note and the check-in photo are
   visible. A missing check-out says "Belum check-out" and "Tidak ada bukti
   check-out."
6. Keep a REST client open and send `POST /api/attendance` with the HRD token.
   The answer is `404` with the standard error body: there is no write route for
   HRD. The refusal is the point of the second use case.

## Read-only boundary

- `POST`, `PUT`, `PATCH` and `DELETE` on `/api/attendance` have no route in the
  attendance service, so they answer `404` at once. This is deliberate: the
  reference code says "no route, by design".
- An employee token on any monitoring read answers `403` from the role guard,
  because the route exists and the role is wrong.
- No service method can change an attendance row for HRD. `MonitoringService`
  has no write method at all.

## Evidence

| Story | Screenshot |
|---|---|
| US-2.1 | [Login with an inline error](screenshots/us-2.1-login-error.png) |
| US-3.1 | [Employee list as HRD](screenshots/us-3.1-employee-list.png) |
| US-4.1 | [Today card, not checked in](screenshots/us-4.1-today-card.png) |
| US-4.2 | [Check-in with a photo preview](screenshots/us-4.2-check-in-preview.png) |
| US-4.4 | [History with a proof open](screenshots/us-4.4-history-photo.png) |
| US-5.1 | [Monitoring table for a range](screenshots/us-5.1-monitoring.png) |
| US-5.2 | [Monitoring detail with proof](screenshots/us-5.2-monitoring-detail.png) |
| US-6.1 | [Forbidden page inside the shell](screenshots/us-6.1-forbidden.png) |

The screenshots show demo accounts on a local database. No token, no real
password and no environment file appears in any image.

## Automated tests

```bash
cd flexi-attend-backend && pnpm test     # guards, auth, employees, health
cd ../FlexiAttend-frontend && pnpm test  # auth, shell, table, API, pages
```

Not covered yet: attendance rule tests (late boundary, duplicate day, duration,
upload checks) and the one end-to-end flow of US-7.2. This is stated in the
known issues of the README.

## Known issues

See [Known issues](../README.md#known-issues). The short list: `/api/docs`
exposes only the auth contract; attendance writes answer `404`, not `403`; the
attendance rule suite is not written.
