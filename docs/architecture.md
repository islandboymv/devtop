# Architecture

Devtop is a Swift package with three targets:

| Target | Folder | What it is |
|---|---|---|
| `Engine` | `Sources/Engine` | Everything that reads or changes the system. No UI, so it is unit-tested and shared by the app and the CLI. |
| `DevtopApp` | `Sources/App` | The Mac app: SwiftUI screens, AppKit tables, the menu bar item. Installed as `Devtop.app`. |
| `devtop` | `Sources/devtop` | The command-line tool. |

## How a refresh works

1. A timer in `Model` (`Sources/App/Model.swift`) fires every 2 seconds while the window is visible, and every 30 seconds while it is hidden.
2. On a background queue, `Sampler.sample()` (`Engine/Sampler.swift`) lists processes with `sysctl`, reads CPU, memory and disk with `proc_pid_rusage`, and finds listening ports with `proc_pidfdinfo`. Expensive details (command line, working folder, ports) are cached per process and refreshed on a staggered schedule.
3. `Watchers` (`App/DevStores.swift`) feeds the same snapshot to the trackers of the modules that are on: agent sessions, alerts, build timing.
4. `Digest` builds what Overview and the menu bar show. It is republished only when its visible text changes, so unchanged data causes no redraw.
5. Back on the main thread, stores publish changes and only the views showing them redraw.

A process is identified by `ProcKey`, its PID **plus start time**, so a recycled PID is never mistaken for the original. Stopping always re-checks this (`Engine/Stop.swift`).

## Engine map

| File | Purpose |
|---|---|
| `Kernel.swift` | Thin wrappers over `libproc` and `sysctl`. |
| `Sampler.swift` | Snapshots of processes and system totals. |
| `Labels.swift` | Friendly names (`next dev` rather than `node`) and the project folder a process belongs to. |
| `Query.swift` | The search syntax: `port:3000 project:shop cpu>20 mem>500`. |
| `Insights.swift` | "Worth a look": port clashes, orphans, duplicates, exposed servers. |
| `Registry.swift` | `PORTS.md` parsing and checks. See [port-registry.md](port-registry.md). |
| `Stacks.swift` | Stack suggestions, saving, and starting parts in their own session with logs. |
| `Logs.swift` | Finding log files for a process or project, and tailing them cheaply. |
| `Agents.swift`, `AgentLog.swift` | Coding-agent sessions, their timeline, and leftovers. |
| `Diagnose.swift` | The "why is my Mac slow" rules, trend alerts and build timing. |
| `Docker.swift` | Docker Engine API over the local socket. |
| `Databases.swift` | DBngin control (through its own helper) and database sizes. |
| `Herd.swift` | Laravel Herd sites from Herd's config files. |
| `NetTop.swift` | Per-process traffic from `nettop`. |
| `History.swift` | SQLite history: per-minute usage, builds, response checks. |
| `Storage.swift` | Cache sizes and cleanup suggestions. |
| `Git.swift` | Branch and changed-file counts. |
| `Paths.swift` | Where data and logs live. |

## App map

| File | Purpose |
|---|---|
| `App.swift` | App entry, window, menu bar item. |
| `Model.swift` | Screens (`Section`), the refresh loop, stopping things. |
| `Modules.swift` | The module list, switches, and the welcome sheet. See [modules.md](modules.md). |
| `DesignSystem.swift` | Shared components. See below. |
| `Views.swift` | Window shell, Overview, inspector, menu bar panel. |
| `Table.swift` | The AppKit outline table for Ports, Projects, Processes and Process Tree. |
| `Screens.swift`, `DevScreens.swift`, `ServiceScreens.swift` | The other screens. |
| `Stores.swift`, `DevStores.swift` | Observable stores per feature. |
| `E2E.swift` | The end-to-end test harness (debug builds only). |

## Design system

`Sources/App/DesignSystem.swift` holds the components every screen uses, so the same kind of thing always looks and behaves the same way:

- Layout: `Screen`, `ScreenBar`, `ScreenNote`, `Block` (titled section), `CardGrid`, `Metrics` (spacing).
- Cards: `.card()`, `CardHeader`, `CardActions`, `InfoRow`, `ProcessLine`, `KeyValue`, `Notice`.
- Controls: `IconButton`, `.primaryAction()`, `.secondaryAction()`, `Pill`, `Dot`, `Tone`.
- Panels: `SheetFrame`, `InspectorHeader`, `InspectorSection`, `.glassSurface()`, `Empty`.

Liquid Glass is used for the navigation and control layer (sidebar, toolbar, search, floating panels, buttons). Content cards stay solid so numbers are easy to read. Every glass API falls back to materials before macOS 26.

`scripts/stamp-sdk.sh` records the real SDK version in the built binary. SwiftPM records the deployment target instead, which makes macOS 26+ show the old design.

## Performance rules

- Nothing heavy on the main thread; sampling runs on a serial utility queue.
- Screens observe only the stores they show. Live numbers live in `Live`, separate from `Model`.
- Each screen sits inside a `GeometryReader` so a changing number re-lays out only that screen.
- Work that costs anything belongs in a module, runs only while needed, and stops when its screen closes (for example, `nettop` runs only while Network is open).

## Tests

- `swift test`: engine unit tests, including real processes, git repositories and SQLite.
- `scripts/e2e.sh`: drives the real app window (debug build) with a stand-in Docker engine. It only touches processes it starts.
