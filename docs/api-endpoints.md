# API Endpoints per User Story

Companion to `docs/system-design.md`, derived from the Jira backlog in project **KAN**
(`akbar18alfatah.atlassian.net`). One section per story: what the story's feature is, which
endpoints it must deliver, and the success/error cases each endpoint must handle.

Stories marked **no HTTP surface** still belong in the backlog — they deliver data model, UI or
tooling and only *consume* endpoints defined elsewhere. That is deliberate: the reviewer should see
that every story maps to something, without inventing endpoints that nobody calls.

---

## 0. Conventions (apply to every endpoint below)

| Topic | Rule |
|---|---|
| Base URL | `http://localhost:8080/api` - one public port, routed to both services by path prefix |
| Prefix | `app.setGlobalPrefix('api')` on both services; the gateway forwards `/api/*` unchanged |
| Gateway | Only `:8080` is published. `/api/auth`, `/api/employees`, `/api/positions`, `/api/docs` go to the auth service; `/api/attendance`, `/api/notifications` go to the attendance service. `/health` and `/health/attendance` expose each app on the same port |
| Auth header | `Authorization: Bearer <jwt>` — HS256, 8 h, claims `sub`, `role`, `employeeId` |
| Roles | `EMPLOYEE`, `HRD_ADMIN` (exactly the `users.role` CHECK values) |
| Success body (single) | The resource object itself, camelCase |
| Success body (list) | `{ "data": [ ... ], "meta": { "page": 1, "limit": 20, "total": 57, "totalPages": 3 } }` |
| Error body | `{ "statusCode": 400, "error": "Bad Request", "message": ["..."], "path": "/api/...", "timestamp": "2026-12-08T03:12:44.120Z" }` — `message` is **always** an array (US-1.3 AC) |
| Error messages | Bahasa Indonesia (UI copy is Indonesian); `error` stays the English HTTP reason phrase |
| Ids | UUID v4 in path/query → malformed value is a `400`, valid but unknown is a `404` |
| Dates | `YYYY-MM-DD` (Jakarta calendar date). Instants in responses are ISO-8601 UTC (`...Z`) |
| Validation | class-validator DTO with `whitelist: true, forbidNonWhitelisted: true, transform: true`; the DTO is the single source of truth (US-1.3) |
| Route order | `/attendance/today`, `/attendance/me`, `/attendance/summary` **must** be registered before `/attendance/:id`, otherwise `today` is parsed as a UUID and returns 400 |
| No stack traces | `AllExceptionsFilter` maps anything unrecognised to `500` with a generic message (NFR-R2) |
| Docs | Swagger at `/api/docs`, JSON at `/api/docs-json` (both public in dev) |

### Status-code policy

| Code | Meaning in this project |
|---|---|
| 200 | Read or update succeeded |
| 201 | Resource created (employee, check-in, check-out) |
| 204 | Soft delete / no-op logout succeeded, empty body |
| 400 | Client input invalid: DTO validation, bad enum, bad date range, bad UUID, bad file type, oversize file |
| 401 | Missing, malformed, expired or revoked-by-deactivation token; also failed login |
| 403 | Valid token, wrong role; also login of an inactive account |
| 404 | Id not found, photo not found, unknown route |
| 409 | Business conflict: duplicate check-in, check-out without check-in, duplicate email/NIK |
| 429 | Login throttle exceeded |
| 500 | Unhandled server error, storage write failure |
| 503 | Database unreachable (`/health` only) |

### Endpoint map

| Story | Feature | Endpoints |
|---|---|---|
| US-1.1 | Foundation: one-command stack | `GET /health` ×2 |
| US-1.2 | Foundation: schema + ERD | — (migration command) |
| US-1.3 | Foundation: API contract + error envelope | `GET /api/docs`, `GET /api/docs-json` ×2 |
| US-2.1 | Login | `POST /auth/login` |
| US-2.2 | Role-based UI | — (consumes `/auth/me`) |
| US-2.3 | RBAC on every route | `GET /auth/me`, `POST /auth/logout` |
| US-3.1 | Employee list | `GET /employees`, `GET /positions` |
| US-3.2 | Create employee + account | `POST /employees` |
| US-3.3 | Update / deactivate employee | `PUT /employees/:id`, `DELETE /employees/:id` |
| US-3.4 | Employee detail + summary | `GET /employees/:id` |
| US-4.1 | Today card | `GET /attendance/today` |
| US-4.2 | Check in with photo | `POST /attendance/check-in` |
| US-4.3 | Check out | `POST /attendance/check-out` |
| US-4.4 | My history + photo preview | `GET /attendance/me`, `GET /attendance/:id/photos/:kind` |
| US-5.1 | HRD monitoring list | `GET /attendance` |
| US-5.2 | HRD attendance detail | `GET /attendance/:id` |
| US-5.3 | Daily summary | `GET /attendance/summary` |
| US-6.1 | App shell | — |
| US-6.2 | Custom components | — (PhotoCapture mirrors check-in rules) |
| US-6.3 | API layer | — (consumes all of the above) |
| US-7.1 | Seed script | — |
| US-7.2 | Rule tests + e2e | — (exercises the above) |
| US-7.3 | Docs + Postman | — (generated from OpenAPI) |
| US-7.4 | Objective verification | — |

**17 endpoints total** (9 on the auth service, 8 on the attendance service), all through `http://localhost:8080/api`, plus two Swagger routes.

### Drift resolution

The stories (KAN-16, KAN-22, KAN-23, KAN-24) are the source of truth, so this document uses `PUT`
and `/attendance*`. `docs/system-design.md` and the diagrams it mirrors are synced to match: the
architecture diagram and service-responsibility table list `PUT`/`DELETE` and the `/attendance*`
routes, and the ERD uses `employees.joined_at`, `attendances.note` and `attendances.duration_minutes`.

---

## EPIC 1 — Foundation & data model

### US-1.1 (KAN-8) — Feature: the whole stack boots with one command

A reviewer runs `docker compose up` and gets Oracle + two services, ordered by healthchecks, with a
`/health` route proving the DB connection that compose then reuses as its own probe.

#### `GET /health` — both services (`/health`, plus `/health/attendance` through the gateway)

| | |
|---|---|
| Auth | **Public** (`@Public()`) — compose healthcheck cannot hold a token |
| Requirements | Same response shape from both services; a `SELECT 1 FROM dual` per request; no DB write; must answer before business modules are exercised |
| Rate limit | none |

**Success — 200**

```json
{
  "status": "ok",
  "service": "auth-employee",
  "version": "0.1.0",
  "uptimeSeconds": 412,
  "db": "up",
  "timestamp": "2026-12-08T03:12:44.120Z"
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| Oracle unreachable / pool exhausted | server | 503 | `["Database tidak tersedia"]` (body keeps `status: "error"`, `db: "down"`) |
| Pool timeout > 3 s | server | 503 | same as above |
| Unexpected error in handler | server | 500 | `["Terjadi kesalahan pada server"]` |

> Health must not throw when the DB is down — it reports 503. If it throws, compose sees a container
> that never becomes healthy and the whole `depends_on` chain stalls with no useful log.

---

### US-1.2 (KAN-9) — Feature: normalized schema with an ERD that matches it

**No HTTP surface.** This story delivers DDL only: `users`, `employees`, `positions`, `attendances`,
`attendance_photos`, the `uq_attendance_day` unique index, the date-range indexes, all FKs with
`ON DELETE NO ACTION`, three sequential hand-written migrations, and the Mermaid ERD in
`docs/diagrams/04-erd.mmd`.

Its contract is consumed by every later story, so it still has requirements:

| Requirement | Detail |
|---|---|
| Command | `pnpm migration:run` / `pnpm migration:revert` documented in the README (US-1.1 AC) |
| Tenant of truth | `employees.joined_at`, `attendances.note`, `attendances.duration_minutes` — the story's names win over the older `join_date` / `notes` / missing duration |
| Enum values API code may send | `role ∈ {EMPLOYEE, HRD_ADMIN}`, `employment_status ∈ {ACTIVE, INACTIVE}`, `status ∈ {PRESENT, LATE}`, `kind ∈ {CHECK_IN, CHECK_OUT}` — a value outside these is a 400 at the DTO, a `CHECK` violation at the DB |
| Seed | `positions` rows (e.g. `ENG`, `HRD`, `FIN`, `OPS`, `MKT`) seeded by migration or the US-7.1 script, because `POST /employees` cannot work without at least one position |
| Error path | A failed migration exits non-zero and prints the Oracle error; it must not leave a half-applied schema (one DDL per migration step, guarded `down()`) |

---

### US-1.3 (KAN-10) — Feature: the contract is fixed before UI work starts

No business endpoints; it makes the *envelope* and the *documentation* exist. Deliverables that
behave like endpoints:

| Route | Auth | Success | Errors |
|---|---|---|---|
| `GET /api/docs` | public (dev) | 200 Swagger UI | 404 when `NODE_ENV=production` and docs are disabled |
| `GET /api/docs-json` | public (dev) | 200 OpenAPI 3 JSON | 500 if the generator throws (a DTO without `@ApiProperty` on a required field) |

Contract requirements every endpoint in this document inherits:

- `@ApiTags`, `@ApiOperation({ summary })`, `@ApiBearerAuth('bearer')`, `@ApiResponse` for the
  success code **and** each error code it can return, with `@ApiProperty({ example })` on every DTO
  field — "documented with its auth requirement and an example body" is the AC.
- Exactly one global filter; no controller-level `@UseFilters`, no `HttpException` message passed as
  a bare string (wrap it in an array) — the AC is "shapes identical across both services".
- The Postman collection is generated from `/api/docs-json`, never hand-edited.

---

## EPIC 2 — Authentication & RBAC

### US-2.1 (KAN-11) — Feature: login with email **or** NIK

One identifier field, so the employee never chooses between two login forms.

#### `POST /auth/login` — auth service

| | |
|---|---|
| Auth | Public (`@Public()`) |
| Throttle | 5 failed attempts per identifier **and** per IP in 15 minutes → `429` (FR-A4) |
| Requirements | `identifier` matched against `email` **or** `nik` (case-insensitive for email); `bcrypt.compare` against `users.password_hash`; reject early when `is_active = 0`; on success sign JWT `{sub, role, employeeId}` (8 h) and stamp `last_login_at`; never log the password or the hash; one generic 401 message so the response cannot be used to enumerate accounts |

**Request**

```json
{ "identifier": "budi@dexa.co.id", "password": "Rahasia#2026" }
```

Validation: `identifier` string 3–150; `password` string 8–72; both required; no other fields
(`forbidNonWhitelisted` → 400 if the client sends `email`).

**Success — 200**

```json
{
  "accessToken": "eyJhbGciOiJIUzI1NiIs...",
  "tokenType": "Bearer",
  "expiresIn": 28800,
  "user": {
    "id": "8f14e45f-ceea-467a-9c05-4f0f0f1a2b3c",
    "email": "budi@dexa.co.id",
    "nik": "3171234567890001",
    "role": "EMPLOYEE",
    "employeeId": "0d1c2b3a-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
    "fullName": "Budi Santoso"
  }
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| Missing/empty `identifier` or `password`; password < 8 chars; unknown field | input | 400 | `["identifier harus diisi"]`, `["password minimal 8 karakter"]`, `["property email should not exist"]` |
| Unknown identifier, or wrong password (same answer) | input | 401 | `["Email/NIK atau password salah"]` |
| Account exists but `is_active = 0` | input | 403 | `["Akun Anda tidak aktif. Hubungi HRD."]` |
| 6th failed attempt in 15 min for that identifier/IP | input | 429 | `["Terlalu banyak percobaan login. Coba lagi dalam 15 menit."]` |
| `employee` row missing for an `EMPLOYEE` account (data defect) | server | 500 | `["Terjadi kesalahan pada server"]` |
| Oracle down | server | 503 | `["Database tidak tersedia"]` |

> Decision to keep: check `is_active` **before** the password comparison, so a deactivated user gets
> 403 even with a wrong password. That is what FR-A3 asks for and it avoids a 401/403 oracle.

---

### US-2.2 (KAN-12) — Feature: menus and routes follow the token role

**No HTTP surface.** The 403 page is the frontend's rendering of the server's 403. It consumes:

- `GET /auth/me` (US-2.3) to resolve the role on a hard refresh.
- The `403` and `404` bodies from any endpoint, mapped by the axios interceptor (US-6.3) — which is
  why the envelope must already be uniform here.

Requirement on the API side: a wrong-role request must return **403 with the standard envelope**, not
a redirect and not an empty body, or the SPA cannot tell "forbidden" from "expired session".

---

### US-2.3 (KAN-13) — Feature: every endpoint is guarded by default

Global `JwtAuthGuard` + `RolesGuard`, with `@Public()` as the only opt-out. Endpoints this story owns:

#### `GET /auth/me` — auth service

| | |
|---|---|
| Auth | Bearer, any role |
| Requirements | Identity comes from `req.user.sub` only — never from a body/query id; returns the linked employee profile so the SPA can render the shell in one request; a deactivated account is refused even with a still-valid token |

**Success — 200**

```json
{
  "id": "8f14e45f-ceea-467a-9c05-4f0f0f1a2b3c",
  "email": "budi@dexa.co.id",
  "nik": "3171234567890001",
  "role": "EMPLOYEE",
  "isActive": true,
  "employee": {
    "id": "0d1c2b3a-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
    "fullName": "Budi Santoso",
    "position": { "id": "a1b2c3d4-...", "code": "ENG", "name": "Engineering" },
    "employmentStatus": "ACTIVE",
    "phone": "081234567890",
    "joinedAt": "2024-03-01"
  },
  "createdAt": "2024-02-28T02:10:00.000Z"
}
```

`employee` is `null` for an `HRD_ADMIN` without an employee record — not a 404.

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| No `Authorization` header | access | 401 | `["Token tidak ditemukan"]` |
| Malformed header (`Basic ...`, `Bearer` with no token) | access | 401 | `["Format token tidak valid"]` |
| Expired token | access | 401 | `["Sesi Anda telah berakhir, silakan login kembali"]` |
| Signature invalid / wrong secret | access | 401 | `["Token tidak valid"]` |
| Valid token whose user is now inactive or deleted | access | 401 | `["Sesi tidak valid, silakan login kembali"]` |
| `sub` is not a UUID (forged but correctly signed) | access | 401 | `["Token tidak valid"]` |
| Oracle down | server | 503 | `["Database tidak tersedia"]` |

#### `POST /auth/logout` — auth service (optional, stateless)

| | |
|---|---|
| Auth | Bearer, any role |
| Requirement | No session store exists (FR-A7), so this is a 204 no-op that exists for client symmetry; it must **not** attempt token blacklisting (no table, no Redis) |

**Success — 204**, empty body.

**Errors:** 401 for every case in the table above (the same token checks apply).

> If you skip this endpoint, delete it from the SPA's logout path: a 404 there would surface as an
> error toast on a successful logout.

---

## EPIC 3 — Employee master data (HRD only)

All five endpoints sit behind `@Roles('HRD_ADMIN')`.

### US-3.1 (KAN-14) — Feature: find one employee in a long list

#### `GET /employees` — auth service

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | All filtering/paging/sorting **server-side**; search matches `full_name` or `nik` (case-insensitive, prefix/contains); position filter via join; single query with `LEFT JOIN positions` so the table needs no second request; `limit` capped at 100 so a client cannot pull the dataset |

**Query**

| Param | Type | Default | Validation |
|---|---|---|---|
| `search` | string | — | ≤ 120 chars |
| `positionId` | uuid | — | must be a UUID (existence is not required — an unknown one returns an empty list) |
| `status` | enum | — | `ACTIVE` \| `INACTIVE` |
| `page` | int | 1 | ≥ 1 |
| `limit` | int | 20 | 1–100 |
| `sort` | enum | `fullName` | `fullName` \| `nik` \| `joinedAt` \| `createdAt` |
| `order` | enum | `asc` | `asc` \| `desc` |

**Success — 200**

```json
{
  "data": [
    {
      "id": "0d1c2b3a-4e5f-4a6b-8c7d-9e0f1a2b3c4d",
      "fullName": "Budi Santoso",
      "nik": "3171234567890001",
      "email": "budi@dexa.co.id",
      "position": { "id": "a1b2c3d4-...", "code": "ENG", "name": "Engineering" },
      "employmentStatus": "ACTIVE",
      "phone": "081234567890",
      "joinedAt": "2024-03-01",
      "isActive": true
    }
  ],
  "meta": { "page": 1, "limit": 20, "total": 57, "totalPages": 3 }
}
```

Empty result is `200` with `data: []` and `total: 0` — never 404.

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| `limit=1000`, `page=0`, `sort=password`, `status=active`, `positionId=abc` | input | 400 | `["limit tidak boleh lebih dari 100"]`, `["status harus salah satu dari ACTIVE, INACTIVE"]` |
| Unknown query key (`?foo=1`) | input | 400 | `["property foo should not exist"]` |
| No token / expired | access | 401 | as US-2.3 |
| `EMPLOYEE` token | access | 403 | `["Anda tidak memiliki akses untuk aksi ini"]` |
| Query timeout / Oracle down | server | 503 | `["Database tidak tersedia"]` |
| Unexpected SQL error | server | 500 | `["Terjadi kesalahan pada server"]` |

#### `GET /positions` — auth service

Reference data for the filter select and the employee form (FR-E7). Read-only by design — there is
no `POST/PUT/DELETE /positions`, because positions are seeded, not edited by HRD in this scope.

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | Ordered by `name`; no pagination (a handful of rows); cached in the SPA, not on the server |

**Success — 200**

```json
{ "data": [ { "id": "a1b2c3d4-...", "code": "ENG", "name": "Engineering" } ] }
```

**Errors:** 401 (no/expired token), 403 (EMPLOYEE), 500/503 (server). No input to get wrong.

---

### US-3.2 (KAN-15) — Feature: create an employee who can log in immediately

#### `POST /employees` — auth service

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | One TypeORM transaction covering `users` + `employees` (all-or-nothing); role fixed to `EMPLOYEE` (HRD accounts only come from the seed); `email` and `nik` stored on `users` because they are the login identifiers; temporary password from `crypto.randomBytes` (12 chars, mixed classes, satisfies the Oracle password rules), bcrypt-hashed (cost ≥ 10) and returned **once**; `is_active = 1`; `employee_id` echoed in the response for the detail link |

**Request**

```json
{
  "fullName": "Siti Aminah",
  "email": "siti.aminah@dexa.co.id",
  "nik": "3171234567890002",
  "positionId": "a1b2c3d4-...",
  "employmentStatus": "ACTIVE",
  "phone": "081298765432",
  "joinedAt": "2026-12-01"
}
```

| Field | Rule |
|---|---|
| `fullName` | required, 2–120 |
| `email` | required, valid email, ≤ 150, lower-cased |
| `nik` | required, exactly 16 digits |
| `positionId` | required, UUID, must exist in `positions` |
| `employmentStatus` | optional, `ACTIVE` (default) \| `INACTIVE` |
| `phone` | optional, ≤ 20, digits/`+`/`-`/space |
| `joinedAt` | optional ISO date, default = today in Asia/Jakarta, cannot be in the future |

**Success — 201**

```json
{
  "employee": {
    "id": "5b6c7d8e-...",
    "fullName": "Siti Aminah",
    "nik": "3171234567890002",
    "email": "siti.aminah@dexa.co.id",
    "position": { "id": "a1b2c3d4-...", "code": "ENG", "name": "Engineering" },
    "employmentStatus": "ACTIVE",
    "phone": "081298765432",
    "joinedAt": "2026-12-01",
    "isActive": true
  },
  "user": { "id": "9c8b7a6f-...", "email": "siti.aminah@dexa.co.id", "nik": "3171234567890002", "role": "EMPLOYEE" },
  "temporaryPassword": "k7Rq#m2Vx9Lp"
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| Missing `fullName`/`email`/`nik`/`positionId` | input | 400 | `["fullName harus diisi"]` … |
| Bad email format, `nik` not 16 digits, `fullName` 1 char, future `joinedAt`, bad enum | input | 400 | `["nik harus terdiri dari 16 digit"]`, `["tanggal bergabung tidak boleh di masa depan"]` |
| `positionId` is a well-formed UUID with no row | input | 400 | `["posisi tidak ditemukan"]` (a field error the form can attach to the select — not a 404, because the *request* is what is wrong) |
| Email already used | input | 409 | `["Email sudah terdaftar"]` |
| NIK already used | input | 409 | `["NIK sudah terdaftar"]` |
| Both clash | input | 409 | `["Email sudah terdaftar", "NIK sudah terdaftar"]` (two entries — the form attaches both) |
| Race: two requests insert the same email (unique violation `ORA-00001`) | input | 409 | mapped from the constraint name, not leaked as 500 |
| No token / expired | access | 401 | as US-2.3 |
| `EMPLOYEE` token | access | 403 | `["Anda tidak memiliki akses untuk aksi ini"]` |
| Insert succeeds, `employees` insert fails | server | 500 | `["Terjadi kesalahan pada server"]` — transaction rolled back, **no** `temporaryPassword` in the body |
| Oracle down | server | 503 | `["Database tidak tersedia"]` |

> AC "the temporary password appears exactly once": there is no `GET` that returns it, no
> `password_hash` field in any response DTO, and no logging of it. Grep the DTOs for
> `temporaryPassword` — it must appear in exactly one response class.

---

### US-3.3 (KAN-16) — Feature: correct, move, deactivate, remove an employee

#### `PUT /employees/:id` — auth service

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | Allow-list only: `fullName`, `email`, `nik`, `positionId`, `employmentStatus`, `phone`, `joinedAt`. Attendance columns do not exist on this DTO, so they cannot be patched. Email/NIK uniqueness ignores the current row. Setting `employmentStatus: "INACTIVE"` also sets `users.is_active = 0` in the same transaction, so the next login attempt returns 403 (FR-E5). Whitelisted body: unknown keys are stripped, never written |

**Request** (partial body is fine; omitted fields keep their value)

```json
{ "fullName": "Siti Aminah Putri", "positionId": "b2c3d4e5-...", "employmentStatus": "INACTIVE" }
```

**Success — 200** — the updated employee object, shaped exactly like `GET /employees/:id`.

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| `id` not a UUID | input | 400 | `["id harus berupa UUID"]` |
| Field validation fails (email format, nik length, empty `fullName`) | input | 400 | per-field, as US-3.2 |
| Unknown `positionId` | input | 400 | `["posisi tidak ditemukan"]` |
| No employee with that id | input | 404 | `["Karyawan tidak ditemukan"]` |
| Email/NIK taken by a *different* employee | input | 409 | `["Email sudah terdaftar"]` / `["NIK sudah terdaftar"]` |
| Body contains `workDate`, `status`, `checkInAt`, `role`, `password` | input | 400 (with `forbidNonWhitelisted`) **or** silently ignored (with stripping) — pick one per environment and document it | `["property workDate should not exist"]` |
| No token | access | 401 | as US-2.3 |
| `EMPLOYEE` token | access | 403 | `["Anda tidak memiliki akses untuk aksi ini"]` |
| Transaction fails halfway (employee updated, user not disabled) | server | 500 | `["Terjadi kesalahan pada server"]` — rolled back, so the account is **not** half-disabled |

> The AC says "fields outside the allow-list are ignored rather than written". That is DTO stripping;
> `forbidNonWhitelisted: true` (US-1.3) turns it into a 400 instead. Keep `whitelist: true` and decide
> deliberately — an explicit 400 is easier to demonstrate than a silent ignore.

#### `DELETE /employees/:id` — auth service (soft delete)

The statement grades "full CRUD"; attendance history must survive, so delete means deactivate.

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | `employees.employment_status = 'INACTIVE'` + `users.is_active = 0` in one transaction; no `DELETE` statement anywhere (FKs are `ON DELETE NO ACTION`); idempotent — deleting an already-inactive employee returns 204 again, not 409 |

**Success — 204**, empty body.

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| `id` not a UUID | input | 400 | `["id harus berupa UUID"]` |
| Unknown id | input | 404 | `["Karyawan tidak ditemukan"]` |
| No token | access | 401 | as US-2.3 |
| `EMPLOYEE` token — including deleting *yourself* | access | 403 | `["Anda tidak memiliki akses untuk aksi ini"]` |
| Update fails | server | 500 | `["Terjadi kesalahan pada server"]` |

---

### US-3.4 (KAN-17) — Feature: one employee, profile plus attendance summary

#### `GET /employees/:id` — auth service

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | Profile with `position` joined **and** `summary` aggregated in SQL (`COUNT` + `SUM(CASE ...)`) over a default range (current month) or `from`/`to`. Counts are never computed in the browser. `absent` = working days in range with no attendance row; keep the aggregate query in the same service method the monitoring summary uses (US-5.3) so the two numbers cannot disagree |

**Query:** `from`, `to` — optional `YYYY-MM-DD`, `from ≤ to`, span ≤ 366 days; default = first and last day of the current Jakarta month.

**Success — 200**

```json
{
  "id": "0d1c2b3a-...",
  "fullName": "Budi Santoso",
  "nik": "3171234567890001",
  "email": "budi@dexa.co.id",
  "position": { "id": "a1b2c3d4-...", "code": "ENG", "name": "Engineering" },
  "employmentStatus": "ACTIVE",
  "phone": "081234567890",
  "joinedAt": "2024-03-01",
  "isActive": true,
  "summary": {
    "from": "2026-12-01",
    "to": "2026-12-31",
    "present": 4,
    "late": 1,
    "absent": 1,
    "totalWorkDays": 6
  }
}
```

An employee with no attendance returns `summary` with zeros, `200` — the empty state is the UI's job.

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| `from`/`to` not `YYYY-MM-DD`, `from > to`, span > 366 days | input | 400 | `["format tanggal harus YYYY-MM-DD"]`, `["tanggal awal tidak boleh setelah tanggal akhir"]` |
| `id` not a UUID | input | 400 | `["id harus berupa UUID"]` |
| Unknown id | input | 404 | `["Karyawan tidak ditemukan"]` |
| No token | access | 401 | as US-2.3 |
| `EMPLOYEE` token | access | 403 | `["Anda tidak memiliki akses untuk aksi ini"]` |
| Aggregate query fails | server | 500 | `["Terjadi kesalahan pada server"]` |

---

## EPIC 4 — WFH attendance (EMPLOYEE)

Both write endpoints are `multipart/form-data`; JSON is rejected by multer before the DTO runs.

### US-4.1 (KAN-18) — Feature: the today card (checked in or not)

#### `GET /attendance/today` — attendance service

| | |
|---|---|
| Auth | Bearer, `EMPLOYEE` |
| Requirements | `employee_id` from the token only; `work_date` derived server-side from the UTC instant in Asia/Jakarta; three states from the single row: `NOT_CHECKED_IN` (no row), `CHECKED_IN` (row, `check_out_at IS NULL`), `COMPLETED` (both); times are server instants; `durationMinutes` computed for display when checked out; no client clock input |

**Success — 200 (no record yet)**

```json
{
  "workDate": "2026-12-08",
  "state": "NOT_CHECKED_IN",
  "checkInAt": null,
  "checkOutAt": null,
  "durationMinutes": null,
  "status": null,
  "photos": []
}
```

**Success — 200 (checked in, late)**

```json
{
  "workDate": "2026-12-08",
  "state": "CHECKED_IN",
  "checkInAt": "2026-12-08T02:14:07.000Z",
  "checkOutAt": null,
  "durationMinutes": null,
  "status": "LATE",
  "photos": [ { "kind": "CHECK_IN", "url": "/api/attendance/2f.../photos/CHECK_IN", "mimeType": "image/jpeg", "sizeBytes": 812345 } ]
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| Query param supplied (`?date=`) | input | 400 | `["property date should not exist"]` — the day is the server's decision |
| No token | access | 401 | as US-2.3 |
| `HRD_ADMIN` token (no employee record — this route is employee-only) | access | 403 | `["Endpoint ini hanya untuk karyawan"]` |
| Employee row missing for the token | server | 500 | `["Terjadi kesalahan pada server"]` |
| Oracle down | server | 503 | `["Database tidak tersedia"]` |

---

### US-4.2 (KAN-19) — Feature: check in with photo proof (the flow the test is about)

#### `POST /attendance/check-in` — attendance service

| | |
|---|---|
| Auth | Bearer, `EMPLOYEE` |
| Content-Type | `multipart/form-data` |
| Requirements | `FileInterceptor('photo')` with multer `limits.fileSize = MAX_UPLOAD_BYTES` (5 MB); three-layer validation: declared mimetype → magic bytes (`FF D8 FF` for JPEG, `89 50 4E 47` for PNG) → size; storage key `employeeId/YYYY-MM-DD/<uuid>.<ext>` through `StorageService` (never a client filename, no path traversal); DB row + photo row in one transaction; `check_in_at = SYS_EXTRACT_UTC(SYSTIMESTAMP)`; `status = LATE` when Jakarta time > `WORK_START` (09:00, configurable), else `PRESENT`; **if the DB write fails, the stored file is deleted** before returning; response includes `photoUrl` behind the authenticated route |
| Note field | optional `note`, ≤ 255 chars |

**Success — 201**

```json
{
  "id": "2f9a8b7c-...",
  "employeeId": "0d1c2b3a-...",
  "workDate": "2026-12-08",
  "checkInAt": "2026-12-08T02:14:07.000Z",
  "checkOutAt": null,
  "status": "LATE",
  "durationMinutes": null,
  "note": "WFH dari Jakarta Selatan",
  "state": "CHECKED_IN",
  "photos": [ { "kind": "CHECK_IN", "url": "/api/attendance/2f9a8b7c-.../photos/CHECK_IN", "mimeType": "image/jpeg", "sizeBytes": 812345 } ]
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| No `photo` part | input | 400 | `["Foto bukti wajib diunggah"]` |
| Two files in `photo` (`MaxCount`) | input | 400 | `["Hanya satu foto yang diizinkan"]` |
| `note` > 255 chars | input | 400 | `["catatan maksimal 255 karakter"]` |
| Declared `text/plain`, `application/pdf`, `image/gif` | input | 400 | `["Format foto harus JPEG atau PNG"]` |
| `image/jpeg` whose bytes are a PDF (magic-byte mismatch) | input | 400 | `["Isi file tidak sesuai dengan format gambar"]` |
| File > 5 MB (`LIMIT_FILE_SIZE`) | input | 400 | `["Ukuran foto maksimal 5 MB"]` (multer raises `413`; the filter maps it to 400 because the story's AC says "rejected with 400 and a readable message" — if you prefer honest HTTP, return 413 with the same envelope and update US-1.3's docs) |
| Already checked in today (`ORA-00001` on `uq_attendance_day`, or a pre-check) | input | 409 | `["Anda sudah check-in hari ini"]` |
| No token | access | 401 | as US-2.3 |
| `HRD_ADMIN` token | access | 403 | `["HRD tidak dapat melakukan check-in"]` |
| Storage write fails (disk full, permission) | server | 500 | `["Gagal menyimpan foto, coba lagi"]` — **no** attendance row created |
| DB insert fails after the file was written | server | 500 | `["Terjadi kesalahan pada server"]` — orphan file deleted by the compensating step |
| Oracle down | server | 503 | `["Database tidak tersedia"]` |

> AC "photo served only through an authenticated route": the response must not contain a path under
> `/uploads`; grep the DTO for `storageKey` — it is an internal column, never in a response body.

---

### US-4.3 (KAN-20) — Feature: check out, with worked duration

#### `POST /attendance/check-out` — attendance service

| | |
|---|---|
| Auth | Bearer, `EMPLOYEE` |
| Content-Type | `multipart/form-data` |
| Requirements | Look up today's row by `(employee_id, today)`. Reject when absent (never checked in) or already closed (second check-out). The second photo is **optional** but validated through the identical pipeline when present; stored with `kind = CHECK_OUT`. `duration_minutes = ROUND((check_out_at - check_in_at) * 1440)` from server timestamps only; set `check_out_at` and `duration_minutes` in one `UPDATE ... WHERE check_out_at IS NULL` so two concurrent requests cannot both win (0 rows updated → 409) |

**Success — 200**

```json
{
  "id": "2f9a8b7c-...",
  "workDate": "2026-12-08",
  "checkInAt": "2026-12-08T02:14:07.000Z",
  "checkOutAt": "2026-12-08T10:02:31.000Z",
  "durationMinutes": 468,
  "status": "LATE",
  "note": null,
  "state": "COMPLETED",
  "photos": [
    { "kind": "CHECK_IN", "url": "/api/attendance/2f9a8b7c-.../photos/CHECK_IN", "mimeType": "image/jpeg", "sizeBytes": 812345 },
    { "kind": "CHECK_OUT", "url": "/api/attendance/2f9a8b7c-.../photos/CHECK_OUT", "mimeType": "image/png", "sizeBytes": 402113 }
  ]
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| No attendance row for today | input | 409 | `["Anda belum check-in hari ini"]` |
| Row already has `check_out_at` | input | 409 | `["Anda sudah check-out hari ini"]` |
| Photo supplied but wrong type / magic bytes / > 5 MB | input | 400 | as US-4.2 |
| Malformed multipart body | input | 400 | `["Permintaan tidak valid"]` |
| No token | access | 401 | as US-2.3 |
| `HRD_ADMIN` token | access | 403 | `["HRD tidak dapat melakukan check-out"]` |
| Storage/DB failure after the file was written | server | 500 | `["Terjadi kesalahan pada server"]` — file removed, existing row untouched |
| Oracle down | server | 503 | `["Database tidak tersedia"]` |

> Two distinct 409s with different messages matter: the UI must tell "you never checked in" from
> "you are done for today". Both use the same envelope, so the SPA branches on `message[0]` (or add a
> stable `code` field later — do not put Indonesian text in a switch).

---

### US-4.4 (KAN-21) — Feature: my own history, with photo preview

#### `GET /attendance/me` — attendance service

| | |
|---|---|
| Auth | Bearer, `EMPLOYEE` |
| Requirements | Scoped by `employee_id` from the token — no request field can widen the result; `from`/`to` default to the current Jakarta month; ordered by `work_date DESC`; uses `idx_attendance_employee_date`; `photos[]` carries URLs, never storage keys |

**Query:** `from`, `to` (`YYYY-MM-DD`, `from ≤ to`, span ≤ 366), `page` (≥ 1), `limit` (1–100, default 31).

**Success — 200**

```json
{
  "data": [
    {
      "id": "2f9a8b7c-...",
      "workDate": "2026-12-08",
      "checkInAt": "2026-12-08T02:14:07.000Z",
      "checkOutAt": "2026-12-08T10:02:31.000Z",
      "durationMinutes": 468,
      "status": "LATE",
      "note": null,
      "photos": [ { "kind": "CHECK_IN", "url": "/api/attendance/2f9a8b7c-.../photos/CHECK_IN", "mimeType": "image/jpeg", "sizeBytes": 812345 } ]
    }
  ],
  "meta": { "page": 1, "limit": 31, "total": 1, "totalPages": 1 }
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| Bad date format, `from > to`, span > 366, `limit=500` | input | 400 | `["tanggal awal tidak boleh setelah tanggal akhir"]` |
| Attempt to pass `employeeId` | input | 400 | `["property employeeId should not exist"]` (ownership is not a client input) |
| No token | access | 401 | as US-2.3 |
| `HRD_ADMIN` token | access | 403 | `["Endpoint ini hanya untuk karyawan"]` |
| Query failure | server | 500 | `["Terjadi kesalahan pada server"]` |

#### `GET /attendance/:id/photos/:kind` — attendance service

One route for both roles (owner or HRD) — the single place where photo access is decided.

| | |
|---|---|
| Auth | Bearer; `EMPLOYEE` (own record only) or `HRD_ADMIN` (any) |
| Requirements | `:kind ∈ {CHECK_IN, CHECK_OUT}`; resolves the photo row through the attendance row; streams bytes with the stored `mime_type`, `Content-Length` and `Cache-Control: private, max-age=300`; `Content-Disposition: inline`; never a public static path, no directory listing; missing file on disk → 404, not 500 |

**Success — 200**, `Content-Type: image/jpeg`, binary body.

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| `id` not a UUID / `kind` not in the enum | input | 400 | `["kind harus salah satu dari CHECK_IN, CHECK_OUT"]` |
| Unknown attendance id | input | 404 | `["Data absensi tidak ditemukan"]` |
| Record exists but has no photo of that kind | input | 404 | `["Foto tidak ditemukan"]` |
| Row exists, file missing on disk | server | 404 | `["Foto tidak ditemukan"]` (log the storage key; do not leak the path) |
| `EMPLOYEE` token for someone else's record | access | 403 | `["Anda tidak memiliki akses ke foto ini"]` |
| No token (the SPA must fetch as a blob, not `<img src>`) | access | 401 | `["Token tidak ditemukan"]` |
| Storage read error | server | 500 | `["Gagal membaca foto"]` |

---

## EPIC 5 — Attendance monitoring (HRD, read-only)

### US-5.1 (KAN-22) — Feature: company-wide attendance table

#### `GET /attendance` — attendance service

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | Filters on `work_date` (never on the UTC timestamp) + `employeeId` + `status`; paginated and sorted server-side; employee name/NIK joined for the table; `idx_attendance_date` used; p95 ≤ 300 ms (NFR-P1); **no write route exists for HRD** on this service — a `POST/PATCH/DELETE /attendance` from HRD must yield 403, not 404 |
| Cross-service read | the attendance service reads `employees`/`positions` read-only through a lookup service (no writes across the boundary) |

**Query:** `from`, `to` (default = today), `employeeId` (uuid), `status` (`PRESENT|LATE`), `page`, `limit` (1–100, default 20), `sort` (`workDate|checkInAt|status`, default `workDate`), `order`.

**Success — 200**

```json
{
  "data": [
    {
      "id": "2f9a8b7c-...",
      "workDate": "2026-12-08",
      "checkInAt": "2026-12-08T02:14:07.000Z",
      "checkOutAt": null,
      "durationMinutes": null,
      "status": "LATE",
      "employee": { "id": "0d1c2b3a-...", "fullName": "Budi Santoso", "nik": "3171234567890001", "position": "Engineering" },
      "photos": [ { "kind": "CHECK_IN", "url": "/api/attendance/2f9a8b7c-.../photos/CHECK_IN", "mimeType": "image/jpeg", "sizeBytes": 812345 } ]
    }
  ],
  "meta": { "page": 1, "limit": 20, "total": 128, "totalPages": 7 }
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| Bad date, `from > to`, span > 366, bad uuid, `status=present` | input | 400 | `["status harus salah satu dari PRESENT, LATE"]` |
| `limit` > 100 | input | 400 | `["limit tidak boleh lebih dari 100"]` |
| No token | access | 401 | as US-2.3 |
| `EMPLOYEE` token | access | 403 | `["Hanya HRD yang dapat melihat data ini"]` |
| `POST /attendance` with an HRD token | access | 403 | `["Anda tidak memiliki akses untuk aksi ini"]` (the guard runs before route resolution) |
| Query failure | server | 500 | `["Terjadi kesalahan pada server"]` |

---

### US-5.2 (KAN-23) — Feature: one record with its proof photo

#### `GET /attendance/:id` — attendance service

| | |
|---|---|
| Auth | Bearer; `HRD_ADMIN` any record, `EMPLOYEE` own record only (403 otherwise) |
| Requirements | Record + employee identity (name, NIK, position) + `photos[]` by kind; one ownership helper shared with the photo route so access is decided in one place; times, `durationMinutes` and `status` always returned even when a photo is missing |

**Success — 200**

```json
{
  "id": "2f9a8b7c-...",
  "workDate": "2026-12-08",
  "checkInAt": "2026-12-08T02:14:07.000Z",
  "checkOutAt": null,
  "durationMinutes": null,
  "status": "LATE",
  "note": "WFH dari Jakarta Selatan",
  "employee": { "id": "0d1c2b3a-...", "fullName": "Budi Santoso", "nik": "3171234567890001", "position": "Engineering" },
  "photos": [ { "kind": "CHECK_IN", "url": "/api/attendance/2f9a8b7c-.../photos/CHECK_IN", "mimeType": "image/jpeg", "sizeBytes": 812345 } ]
}
```

`photos` may be `[]`; the panel then shows the times and status only.

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| `id` not a UUID | input | 400 | `["id harus berupa UUID"]` |
| Unknown id | input | 404 | `["Data absensi tidak ditemukan"]` |
| No token | access | 401 | as US-2.3 |
| `EMPLOYEE` token for another employee's record | access | 403 | `["Anda tidak memiliki akses ke data ini"]` |
| Join/query failure | server | 500 | `["Terjadi kesalahan pada server"]` |

> 404 before 403 for an employee asking about someone else's id is a deliberate choice; flip it
> (403 first) if you prefer not to confirm that an id exists. Either way, do it in the shared helper.

---

### US-5.3 (KAN-24) — Feature: present / late / not-checked-in for a day

#### `GET /attendance/summary` — attendance service

| | |
|---|---|
| Auth | Bearer, `HRD_ADMIN` |
| Requirements | One aggregate query for `present`, `late`, and the count of active employees with no row for that `work_date`; `notCheckedIn = activeEmployees - (present + late)` so a new joiner never disappears; only `ACTIVE` employees counted; `totalEmployees` = active headcount; must agree with `GET /attendance?from=d&to=d` for the same date |

**Query:** `date` — optional `YYYY-MM-DD`, default today in Asia/Jakarta.

**Success — 200**

```json
{
  "date": "2026-12-08",
  "present": 3,
  "late": 2,
  "notCheckedIn": 18,
  "totalEmployees": 23,
  "checkedOut": 4
}
```

**Errors**

| Case | From | Code | `message` |
|---|---|---|---|
| `date=2026-13-01`, `date=kemarin` | input | 400 | `["format tanggal harus YYYY-MM-DD"]` |
| Date more than 366 days in the past/future | input | 400 | `["tanggal di luar rentang yang didukung"]` |
| No token | access | 401 | as US-2.3 |
| `EMPLOYEE` token | access | 403 | `["Hanya HRD yang dapat melihat ringkasan ini"]` |
| Aggregate failure | server | 500 | `["Terjadi kesalahan pada server"]` |

---

## EPIC 6 — App shell & custom components

**No HTTP surface in this epic.** These stories consume the contract:

| Story | Feature | Consumes |
|---|---|---|
| US-6.1 (KAN-25) | Shell: sidebar, topbar, role nav, 403/404 pages | `GET /auth/me` on boot; renders `403`/`404` from the envelope |
| US-6.2 (KAN-26) | Custom components: `PhotoCapture`, `DataTable`, `FormField`, `StatusBadge`, `Toast`, `EmptyState`, `ConfirmDialog` | `PhotoCapture` must mirror `POST /attendance/check-in` exactly (JPEG/PNG, ≤ 5 MB, one file) — same limits as the server, never looser |
| US-6.3 (KAN-27) | API layer: axios instance, interceptors, OpenAPI types, TanStack Query hooks | every endpoint here; maps `{statusCode, message[]}` to a typed error; 401 → clear session + redirect; multipart bypasses the JSON transform but keeps the interceptor |

The only API-side requirement these stories add: **the envelope and the status codes above must not
change after the SPA is wired** — the interceptors key off `statusCode` and `message[]`.

---

## EPIC 7 — QA & delivery

**No HTTP surface.**

| Story | Feature | Touches |
|---|---|---|
| US-7.1 (KAN-28) | Seed + demo data | writes through the repositories, not through the endpoints; must satisfy the same CHECK constraints, so it also proves US-1.2 |
| US-7.2 (KAN-29) | Attendance rule tests + one e2e | e2e = `POST /auth/login` (EMPLOYEE) → `POST /attendance/check-in` with a generated JPEG → `GET /attendance?from&to` (HRD) → `POST /attendance/check-in` with the HRD token expecting 403 |
| US-7.3 (KAN-30) | README, Postman, screenshots | Postman is generated from `GET /api/docs-json`; document the 17 endpoints and both env var sets |
| US-7.4 (KAN-31) | Objective checklist | full CRUD evidence = `POST`/`GET`/`PUT`/`DELETE /employees`, plus the read-only boundary on attendance (403) |

---

## Cross-cutting error matrix (what the reviewer will try)

| Attempt | Expected |
|---|---|
| No token on any business route | 401, envelope intact |
| `Authorization: Bearer` + garbage | 401 |
| Expired token (edit `exp` or wait 8 h) | 401 |
| EMPLOYEE token on `/employees*`, `/attendance` (list), `/attendance/summary` | 403 |
| HRD token on `/attendance/today`, `/check-in`, `/check-out`, `/attendance/me` | 403 |
| EMPLOYEE token on someone else's `/attendance/:id` and its photo | 403 |
| Unknown id (valid UUID) | 404 |
| Malformed UUID in path | 400 |
| Malformed JSON body | 400 (`Bad Request` from the body parser, still wrapped by the filter) |
| `Content-Type: application/json` on check-in | 400/415 — assert it is a wrapped envelope, not a bare Nest error |
| 5 MB + 1 byte photo | 400 (or 413 if you chose honest HTTP) |
| 6th login attempt in 15 min | 429 |
| Login as a deactivated employee | 403 |
| Two check-ins in parallel (two tabs) | exactly one 201, one 409 — the unique index decides |
| Check-out twice | first 200, second 409 with a different message |
| `GET /api/attendance/today` when the route order is wrong | would 400 "id harus UUID" — the regression test for route ordering |
