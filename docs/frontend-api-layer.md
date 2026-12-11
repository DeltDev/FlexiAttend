# Frontend API layer

One client talks to the API. Screens never call `fetch` or `axios` directly.

## One address

`src/api/client.ts` builds the axios instance with `baseURL: /api`. The browser
sees one origin:

- in development, Vite forwards `/api/auth`, `/api/employees`, `/api/positions`
  and `/api/docs` to the auth app, and `/api/attendance` and
  `/api/notifications` to the attendance app;
- in the container, nginx does the same on port 8080.

No host string exists in a screen. `VITE_API_BASE_URL` overrides the base only
when the stack moves.

## Interceptors

- Request: adds `Authorization: Bearer <token>` when a session exists. Uploads
  use `FormData` and keep the same header; the browser sets the multipart
  boundary, so no code sets `Content-Type` by hand.
- Response:
  - 401 clears the token and the cached user, then goes to
    `/login?expired=1` once. A page that is already `/login` is left alone.
  - 403 stays on the page. `RequireAuth` renders `/forbidden` inside the shell,
    so the menu and the way back remain.
  - every other failure becomes an `ApiError` with the server's status and its
    `message` array, unchanged. Screens show the server's Indonesian text.

## Generated types

`docs/openapi.auth.json` and `docs/openapi.attendance.json` hold the saved
contract. Regenerate after a backend change:

```bash
curl -s http://localhost:8080/api/docs-json -o docs/openapi.auth.json
docker exec flexiattend-attendance node -e \
  "fetch('http://127.0.0.1:3002/api/docs-json').then(r=>r.text()).then(t=>process.stdout.write(t))" \
  > docs/openapi.attendance.json
cd FlexiAttend-frontend && pnpm gen:api
```

Output: `src/api/generated/auth.ts` and `src/api/generated/attendance.ts`.
`DailySummary` in `src/api/types.ts` is already the generated schema. The other
view types in that file are still written by hand and move over as each screen
is touched.

## Refresh map

There is no query cache. Each screen loads on mount and on a route or filter
change, so the page you land on is always fresh. Writes that change another
screen have an explicit follow-up:

| Action | Also refresh |
|---|---|
| Check-in | Today card, my history |
| Check-out | Today card, my history |
| Employee create / update / deactivate | Employee list, employee detail |
| Photo upload | The row's photo URLs (new URL after the write) |

A write that lands on a screen already open is refreshed by navigating to it;
no screen reads a stale list from memory.
