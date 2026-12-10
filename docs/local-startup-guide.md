# Local startup guide - no app containers

This guide runs everything on the host. Docker runs Oracle only. There is no
`docker-compose.yml`, no nginx gateway, and no container for the Nest apps or
the React app.

```
Oracle 26ai Free Lite   Docker container, port 1521   (data in a named volume)
auth-employee           host, port 3001
attendance              host, port 3002
React SPA (Vite)        host, port 5173
```

The browser talks to Vite on 5173. Vite sends each `/api/...` prefix to the app
that owns it, so no CORS rule and no gateway are needed.

## What you need

- Docker Desktop, running a Linux container (4 GB RAM or more). Oracle is the
  only container.
- Node 24 and pnpm 10 on the PATH.
- Git Bash on Windows.
- The repository root as the working folder, for example
  `D:/Dexa Group Technical Test`.

If the Docker stack was ever started, stop it first. It holds ports 1521 and
8080.

```bash
docker compose down
```

## Step 1 - Install the dependencies

```bash
cd flexi-attend-backend
pnpm install
cd ../FlexiAttend-frontend
pnpm install
```

## Step 2 - Create the environment file

```bash
cd "D:/Dexa Group Technical Test"
cp .env.example .env
```

Open `.env` and set the database host to `localhost`. The template uses `db`,
which is the compose service name and does not exist here.

```dotenv
DB_HOST=localhost
DB_PORT=1521
DB_SERVICE_NAME=FREEPDB1
DB_USER=dexa
DB_PASSWORD=DexaPass2026
```

## Step 3 - Start Oracle in one container

Run this from the repository root. The mount of `docker/oracle/setup` is
required: that script creates the `DEXA_DATA` tablespace and the `dexa` user on
the first start of the volume.

```bash
docker run -d --name flexiattend-oracle \
  -p 1521:1521 \
  -e ORACLE_PWD=DexaPass2026 \
  -e DB_USER=dexa \
  -e DB_PASSWORD=DexaPass2026 \
  -v "$(pwd)/docker/oracle/setup:/opt/oracle/scripts/startup:ro" \
  -v flexiattend-oracle-data:/opt/oracle/oradata \
  container-registry.oracle.com/database/free:latest-lite
```

Oracle needs about one minute on the first start. Run this check until it
prints `0`:

```bash
docker exec flexiattend-oracle /opt/oracle/checkDBStatus.sh; echo $?
```

`5` means the database is still starting. Wait 15 seconds and run it again.

Then confirm that the app user works:

```bash
docker exec -it flexiattend-oracle \
  sqlplus dexa/DexaPass2026@//localhost:1521/FREEPDB1
```

Run `select 1 from dual;` and then `exit`. `ORA-01017` means the app user is
missing, so the startup script did not run. See Troubleshooting.

## Step 4 - Load the environment into your shell

The apps do not read `.env` by themselves. Load it in every terminal that runs
an app:

```bash
cd "D:/Dexa Group Technical Test"
set -a; . ./.env; set +a
export DB_HOST=localhost
```

## Step 5 - Run the database migration

```bash
cd flexi-attend-backend
pnpm migration:run
```

The command runs `migrations/run-migrations.sh`. It sends the four SQL files to
the Oracle container in name order, then checks the five tables and their key
columns. It does not use docker compose. The container name comes from
`ORACLE_CONTAINER` and _defaults to `flexiattend-oracle`.

A last line of `Migrations applied. All 5 tables exist with the designed
columns.` means it worked.

## Step 6 - Load the demo data

```bash
cd flexi-attend-backend
pnpm seed
```

The seeder clears users, employees, attendances and attendance_photos, then
writes one HRD admin, five employees and two weeks of weekday attendance. It
keeps the positions from Step 5.

A last line of `Seed complete.` means it worked. The accounts are:

| Role | E-mail | Password |
| --- | --- | --- |
| HRD admin | `hrd@dexa.co.id` | `Rahasia#2026` |
| Employee | `budi@dexa.co.id` | `Rahasia#2026` |

## Step 7 - Start both apps

Use two terminals. In both, do Step 4 first. The apps read `PORT_AUTH` (3001)
and `PORT_ATTENDANCE` (3002) from `.env`, so the ports match the Vite proxy.

Terminal A:

```bash
cd flexi-attend-backend
pnpm exec nest start auth-employee --watch
```

Terminal B:

```bash
cd flexi-attend-backend
pnpm exec nest start attendance --watch
```

Check both health routes. Each returns `200` and `{"status":"ok"}`:

```bash
curl -i http://localhost:3001/health
curl -i http://localhost:3002/health
```

`503` means the database is not reachable. Check that Oracle is up and that
`DB_HOST` is `localhost`.

## Step 8 - Start the React app

Terminal C:

```bash
cd FlexiAttend-frontend
pnpm dev
```

Open <http://localhost:5173>.

Vite sends `/api/auth`, `/api/employees`, `/api/positions` and `/api/docs` to
3001, and `/api/attendance` and `/api/notifications` to 3002. To use other
ports, start Vite with `VITE_AUTH_URL` or `VITE_ATTENDANCE_URL` set.

## Step 9 - Stop everything

```bash
docker stop flexiattend-oracle      # data stays in the volume
docker start flexiattend-oracle     # start it again later
```

To delete the database and start empty:

```bash
docker rm -f flexiattend-oracle
docker volume rm flexiattend-oracle-data
```

Stop the three host terminals with `Ctrl+C`.

## Troubleshooting

| Symptom | Cause and fix |
| --- | --- |
| `port is already allocated` on 1521 | The Docker stack is running. Run `docker compose down`, or publish another port and set `DB_PORT`. |
| `ORA-01017: invalid username/password` | The `dexa` user was never created. The startup script runs only on a fresh volume. Remove the container and the volume, then repeat Step 3. |
| Health returns `503` | `DB_HOST` is still `db`, or Oracle is not ready yet. Set `DB_HOST=localhost` and check Step 3. |
| `Failed to connect` from the SPA | One of the two apps is not running, or Vite was started before them. Start the apps, then reload the page. |
| The apps answer on a random port | An open shell has `PORT` set to a value you did not want. The apps use `PORT_AUTH` and `PORT_ATTENDANCE` first, and ignore an empty or `0` `PORT`. |
| `bash: command not found` from `pnpm migration:run` | Git Bash is not on the `PATH`. Start the command from a Git Bash window instead. |
| The Oracle container exits at once | Docker has less than 4 GB of memory, or the host path in the `-v` mount is wrong. Check `docker logs flexiattend-oracle`. |

## Note on the Docker stack

`docker-compose.yml` and `docker/nginx/default.conf` still exist for the
one-command demo. This guide does not use them. Both ways share the same
database setup script and the same `.env` keys.
