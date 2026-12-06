# Privacy

Devtop runs entirely on your Mac. It has no accounts, analytics or telemetry, and it sends nothing anywhere.

## What it reads

| What | Why |
|---|---|
| Process list, CPU, memory, disk, threads (kernel APIs) | The core of the app. |
| Command line and working folder of **your own** processes | Friendly names and which project a process belongs to. |
| Listening sockets and open files of a process you select | Ports, the inspector, and finding log files. |
| `.git` folders of running projects | Branch and changed-file counts (Git status module). |
| `PORTS.md` | Port ownership (Port registry module). |
| `DB_CONNECTION`, `DB_PORT`, `DB_DATABASE`, `DATABASE_URL` (password removed), `REDIS_PORT` and similar keys from a project's `.env` | Which projects use which database (Databases module). All other keys, including passwords, are skipped. |
| Docker socket, DBngin's helper, Herd's config files | Their modules. |

It **never** reads other processes' environment variables, keychains, browser data or file contents beyond the above.

## What it stores

All under `~/Library/Application Support/Devtop` and `~/Library/Logs/Devtop`, readable only by you:

- `history.sqlite`: one row a minute for each project (CPU and memory), build durations and response times. Kept 30 days (builds 180 days). Clear it in Settings › Data.
- `agents.json`: coding-agent session timelines (process names and ports, never conversations). Kept 7 days.
- `stacks.json`, `running.json`: your saved stacks and what Devtop started.
- Logs of stack parts you start.
- `widget.json` and `widget-icons/`: the small summary the desktop widgets show (CPU, memory, disk and network figures; your running servers, projects, coding agents and alerts by name and port; framework logos). Rewritten every few seconds while Devtop runs. The widgets can only read this folder; they have no network access.

## Network access

Devtop makes network requests only:
- to a **local** server when you click Check, or choose to watch its response time,
- to the local Docker socket,
- while a tunnel (ngrok or cloudflared) is running, to that tunnel's own API on `127.0.0.1`, to read its public address. Nothing leaves your Mac,
- for reverse DNS on the Network screen, to show host names,
- once a day, to fetch the update feed (`appcast.xml`) from the project website. Sparkle sends no personal data or system profile; you can turn checks off in Settings › General.
