# FlexiAttend

Flexible attendance app. Oracle + two NestJS apps + one nginx gateway, started
with one command.

```
.
|-- docker-compose.yml          the whole stack
|-- .env.example                every key the stack reads
|-- docker/nginx/default.conf   gateway routing on port 8080
|-- docker/oracle/setup/        creates the DEXA_DATA tablespace and dexa user
|-- flexi-attend-backend/       monorepo: apps/auth-employee, apps/attendance, libs/common
|-- FlexiAttend-frontend/       SPA
`-- docs/                       API contract and system design
```

## Quickstart

Needs Docker Desktop (Linux containers, 4 GB RAM or more) and pnpm 10.

**1. Create your environment file**

```bash
cp .env.example .env
```

The defaults work as they are. Change `JWT_SECRET` before you share the stack.

**2. Start the stack**

```bash
docker compose up -d
```

Wait for `docker compose ps` to show `db`, `auth-service`, `attendance-service`
and `web` as `healthy`. That is the only command you need. Compose starts the
database first, then both apps, then the gateway.

**3. Run the database migration**

```bash
cd flexi-attend-backend
pnpm install
pnpm migration:run
pnpm seed
```

This runs `migrations/run-migrations.sh` against the Oracle container. It
applies the four SQL files, seeds the position reference data, and then
checks that the five tables and their key columns exist. The script does not
use docker compose, so it works for the stack and for a host-only run. Set
`ORACLE_CONTAINER` if your container has another name.

`pnpm seed` then fills the demo data: one HRD admin, five employees and two
weeks of attendance with a late day and two missing days. It clears the four
demo tables first, so you can run it again at any time. It does not touch
`positions`. Log in as `hrd@dexa.co.id` or `budi@dexa.co.id`; the password for
every seed account is `Rahasia#2026`.

**4. Open the app**

| What | Address |
| --- | --- |
| Auth service health | <http://localhost:8080/health> |
| Attendance service health | <http://localhost:8080/health/attendance> |
| API (both apps) | <http://localhost:8080/api> |

Both health routes return `200` and `{"status":"ok"}` when the database is
reachable. They return `503` when it is not.

### Oracle warm-up

Oracle needs about one minute on the first start, and the image download is
about 2.7 GB. The apps wait for the database healthcheck, so a slow start is
normal and is not a hang. Follow the boot with:

```bash
docker compose logs -f db
```

The stack is ready when `docker compose ps` shows every service as `healthy`.

### One public port

Only `web` publishes a port (8080). The apps listen on 3001 and 3002 inside the
compose network. nginx routes `/api/auth`, `/api/employees`, `/api/positions`
and `/api/docs` to the auth app, and `/api/attendance` and `/api/notifications`
to the attendance app.

## Run without the app containers

To run Oracle in one container and both apps and the SPA on the host, with no
compose file and no gateway, follow
[docs/local-startup-guide.md](docs/local-startup-guide.md).

## Stop the stack

```bash
docker compose down       # keep the database volume
docker compose down -v    # delete the volume too, next start is empty
```

## Run an app on the host

For local work without Docker, set `DB_HOST=localhost` in `.env` and start one
app:

```bash
cd flexi-attend-backend
pnpm install
pnpm exec nest start auth-employee    # port 3001
pnpm exec nest start attendance       # port 3002
```

## Tests

```bash
cd flexi-attend-backend
pnpm test
```
