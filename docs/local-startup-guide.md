# Local startup guide - Windows, host apps, Docker for Oracle

This guide runs the two Nest apps and the React app on Windows. Docker runs
Oracle only.

```
Oracle 26ai Free Lite   Docker container, port 1521   (data in a named volume)
auth-employee           host, port 3001
attendance              host, port 3002
React SPA (Vite)        host, port 5173
```

The browser talks to Vite on 5173. Vite sends each `/api/...` prefix to the app
that owns it, so no CORS rule and no gateway are needed.

## Which terminal to use

Use **Git Bash**, not PowerShell and not `cmd.exe`. Every command in this guide
is copy-paste ready in Git Bash.

- Open it from the Start menu: **Git Bash**.
- Or from VS Code / VSCodium: **Terminal > New Terminal**, then pick
  **Git Bash** in the terminal dropdown.

Why: `pnpm migration:run` starts `migrations/run-migrations.sh`, and the `.env`
loading uses `set -a; . ./.env`. PowerShell cannot run either one.

If you must use PowerShell, each step has a **PowerShell** line.

## What you need

- Docker Desktop, running Linux containers, 4 GB RAM or more.
- Node 24 and pnpm 10 on the `PATH`. Check with `node -v` and `pnpm -v`.
- Git Bash.
- The repository at `D:/Dexa Group Technical Test`. If your path is different,
  change it in every command below.

If the Docker stack was ever started, stop it first. It holds ports 1521 and
8080.

```bash
docker compose down
```

## Step 1 - Install the dependencies

```bash
cd "D:/Dexa Group Technical Test/flexi-attend-backend"
pnpm install
cd "../FlexiAttend-frontend"
pnpm install
```

## Step 2 - Create the environment file

```bash
cd "D:/Dexa Group Technical Test"
cp .env.example .env
```

PowerShell:

```powershell
Copy-Item .env.example .env
```

Open `.env` in an editor and set the database host to `localhost`. The template
uses `db`, which is the compose service name and does not exist here.

```dotenv
DB_HOST=localhost
DB_PORT=1521
DB_SERVICE_NAME=FREEPDB1
DB_USER=dexa
DB_PASSWORD=DexaPass2026
```

Also check that `PORT_AUTH=3001` and `PORT_ATTENDANCE=3002` are present. Your
shell may already have a `PORT` variable; the apps read the two named ports
first, so that is safe.

## Step 3 - Start Oracle in one container

Run this from the repository root. The mount of `docker/oracle/setup` is
required: that script creates the `DEXA_DATA` tablespace and the `dexa` user on
the first start of the volume.

Git Bash - one line, so no line-continuation problem:

```bash
docker run -d --name flexiattend-oracle -p 1521:1521 -e ORACLE_PWD=DexaPass2026 -e DB_USER=dexa -e DB_PASSWORD=DexaPass2026 -v "D:/Dexa Group Technical Test/docker/oracle/setup:/opt/oracle/scripts/startup:ro" -v flexiattend-oracle-data:/opt/oracle/oradata container-registry.oracle.com/database/free:latest-lite
```

PowerShell - the same command with backticks:

```powershell
docker run -d --name flexiattend-oracle `
  -p 1521:1521 `
  -e ORACLE_PWD=DexaPass2026 `
  -e DB_USER=dexa `
  -e DB_PASSWORD=DexaPass2026 `
  -v "D:/Dexa Group Technical Test/docker/oracle/setup:/opt/oracle/scripts/startup:ro" `
  -v flexiattend-oracle-data:/opt/oracle/oradata `
  container-registry.oracle.com/database/free:latest-lite
```

Windows notes:

- Write the bind mount as `D:/...`, not `/d/...`. Docker Desktop on Windows
  reads the `D:/` form. Keep the quotes: your path has spaces.
- Do not use `$(pwd)` in a PowerShell window. It prints
  `Get-Location` text and Docker rejects the mount.

Oracle needs about one minute on the first start. Check the container status
until it says `healthy`:

```bash
docker ps --filter name=flexiattend-oracle
```

Then confirm that the app user works:

```bash
docker exec -i flexiattend-oracle bash -c "echo 'select 1 from dual; exit;' | sqlplus -s dexa/DexaPass2026@//localhost:1521/FREEPDB1"
```

`1` means the app user exists. `ORA-01017` means it does not: the startup script
did not run, so see Troubleshooting.

PowerShell note: leave out `-it`. Git Bash and PowerShell both dislike a TTY on
Windows, and `-i` is enough here.

## Step 4 - Load the environment into your shell

The apps do not read `.env` by themselves. Load it in every terminal that runs
an app.

Git Bash:

```bash
cd "D:/Dexa Group Technical Test"
set -a; . ./.env; set +a
export DB_HOST=localhost
```

PowerShell:

```powershell
cd "D:\Dexa Group Technical Test"
Get-Content .env | ForEach-Object {
  if ($_ -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
    [Environment]::SetEnvironmentVariable($matches[1], $matches[2].Trim('"'), 'Process')
  }
}
$env:DB_HOST = 'localhost'
```

## Step 5 - Run the database migration

```bash
cd "D:/Dexa Group Technical Test/flexi-attend-backend"
pnpm migration:run
```

PowerShell: `bash migrations/run-migrations.sh` from the same folder. The
script needs Git Bash, so this call works only if `bash` is on the `PATH`.

The command sends the four SQL files to the Oracle container in name order,
then checks the five tables and their key columns. The container name comes
from `ORACLE_CONTAINER` and defaults to `flexiattend-oracle`.

A last line of `Migrations applied. All 5 tables exist with the designed
columns.` means it worked.

## Step 6 - Load the demo data

```bash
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

Use two more terminals. In both, do Step 4 first. The apps read `PORT_AUTH`
(3001) and `PORT_ATTENDANCE` (3002) from `.env`, so the ports match the Vite
proxy.

Terminal A:

```bash
cd "D:/Dexa Group Technical Test/flexi-attend-backend"
pnpm exec nest start auth-employee --watch
```

Terminal B:

```bash
cd "D:/Dexa Group Technical Test/flexi-attend-backend"
pnpm exec nest start attendance --watch
```

Each app prints `auth-employee listens on port 3001` or `attendance listens on
port 3002` when it is ready. The first start compiles with rspack and takes 30
to 60 seconds.

Check both health routes. Each returns `200` and `{"status":"ok"}`:

```bash
curl -i http://127.0.0.1:3001/health
curl -i http://127.0.0.1:3002/health
```

`503` means the database is not reachable. Check that Oracle is up and that
`DB_HOST` is `localhost`. No answer at all means the app is still compiling, or
it exited: read its terminal.

If Windows says `curl` is not found, use `curl.exe`; PowerShell has an alias
called `curl` that is not the real one.

## Step 8 - Check the API contract

The two docs routes prove US-1.3 is live:

```bash
curl -s http://127.0.0.1:3001/api/docs-json | head -c 200
curl -s -o /dev/null -w "%{http_code}\n" http://127.0.0.1:3001/api/docs
```

Open <http://127.0.0.1:3001/api/docs> in a browser for the Swagger UI, and
<http://127.0.0.1:3002/api/docs> for the attendance service.

Check the error envelope. This asks for a route that does not exist, both with
and without a bad body:

```bash
curl -s http://127.0.0.1:3001/api/nothing-here
```

The body must look like this, and `message` must be an array:

```json
{"statusCode":404,"error":"Not Found","message":["Cannot GET /api/nothing-here"],"path":"/api/nothing-here","timestamp":"2026-12-10T05:12:44.120Z"}
```

## Step 9 - Generate the Postman collections

Both apps must be running.

```bash
cd "D:/Dexa Group Technical Test/flexi-attend-backend"
pnpm docs:postman
```

The command reads `GET /api/docs-json` from each app and writes:

```
docs/postman/flexiattend-auth.postman_collection.json
docs/postman/flexiattend-attendance.postman_collection.json
```

In Postman: **Import > File**, pick both files, then set `baseUrl` in the
collection variables to `http://localhost:3001` for auth and
`http://localhost:3002` for attendance. Never edit the files by hand: a route
change means you run the command again.

## Step 10 - Start the React app

Terminal C:

```bash
cd "D:/Dexa Group Technical Test/FlexiAttend-frontend"
pnpm dev
```

Open <http://localhost:5173>.

Vite sends `/api/auth`, `/api/employees`, `/api/positions` and `/api/docs` to
3001, and `/api/attendance` and `/api/notifications` to 3002. To use other
ports, start Vite with `VITE_AUTH_URL` or `VITE_ATTENDANCE_URL` set.

If port 5173 is taken, Vite picks the next free port and says which one. Read
its output instead of assuming 5173.

## Step 11 - Stop everything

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
| `invalid reference format` from `docker run` | The `-v` path came from `$(pwd)` or `/d/...`. Write it as `"D:/..."` with quotes. |
| `the input device is not a TTY` | Drop `-it` and use `-i` on Windows. |
| `JavaScript heap out of memory` at start | Windows is out of free memory. Close other apps, or run one service at a time. |
| The Oracle container exits at once | Docker has less than 4 GB of memory, or the host path in the `-v` mount is wrong. Check `docker logs flexiattend-oracle`. |

## Note on the Docker stack

`docker-compose.yml` and `docker/nginx/default.conf` still exist for the
one-command demo on port 8080. This guide does not use them. Both ways share
the same database setup script and the same `.env` keys.
