# Architecture

Devtop is a Swift package with four targets:

| Target | Folder | What it is |
|---|---|---|
| `Engine` | `Sources/Engine` | Everything that reads or changes the system. No UI, so it is unit-tested and shared by the app and the CLI. |
| `DevtopUI` | `Sources/App` | The Mac app: SwiftUI screens, the AppKit process table, the menu bar item. A library, so UI tests can use it. |
| `DevtopApp` | `Sources/Main` | A few lines that start `DevtopUI`. Installed as `Devtop.app`. |
| `devtop` | `Sources/devtop` | The command-line tool. |

## How a refresh works

1. A timer in `Model` (`Sources/App/Model.swift`) fires every 2 seconds (the default) while the window is visible. While it is hidden, a full sample runs every 30 seconds; in between, only system totals are read for the menu bar.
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
| `Tunnels.swift` | Public tunnels (ngrok, cloudflared, Expose, localtunnel). |
| `Domains.swift` | Local names (`shop.test`, `mail.local`) and the port each reaches. |
| `Registry.swift` | `PORTS.md` parsing and checks. See [port-registry.md](port-registry.md). |
| `Stacks.swift` | Stack suggestions, saving, and starting parts in their own session with logs. |
| `Logs.swift` | Finding log files for a process or project, and tailing them cheaply. |
| `Agents.swift`, `AgentLog.swift` | Coding-agent sessions, their timeline, and leftovers. |
| `Diagnose.swift` | The "why is my Mac slow" rules, trend alerts and build timing. |
| `Docker.swift` | Docker Engine API over the local socket. |
| `Databases.swift` | Database servers from DBngin, Homebrew or started by hand, DBngin control and database sizes. |
| `Brew.swift` | `brew services`: state, start, stop, restart. |
| `LocalModels.swift` | Models a local model server (Ollama) has loaded. |
| `Herd.swift` | Laravel Herd sites from Herd's config files. |
| `NetTop.swift` | Per-process traffic from `nettop`. |
| `History.swift` | SQLite history: per-minute usage, builds, response checks. |
| `Storage.swift` | Cache sizes and cleanup suggestions. |
| `Git.swift` | Branch and changed-file counts. |
| `Paths.swift` | Where data and logs live. |
| `Stop.swift` | Stopping a process safely. |

## App map

| File | Purpose |
|---|---|
| `App.swift` | App entry, window, menu bar item. |
| `Model.swift` | Screens (`Section`), the refresh loop, stopping things. |
| `Modules.swift` | The module list, switches, and the welcome sheet. See [modules.md](modules.md). |
| `DesignSystem.swift` | Shared components. See below. |
| `Views.swift` | Window shell, sidebar, Overview, inspector, menu bar panel. |
| `Table.swift` | The AppKit outline table for Processes, in its List and Tree views. |
| `DevScreens.swift` | Projects (with stacks), the log viewer, Diagnose. |
| `PortsScreen.swift`, `DomainScreens.swift` | Servers: ports, containers, Herd sites, the port registry, local domains. |
| `ServiceScreens.swift` | Services (databases and Homebrew services) and Network. |
| `Screens.swift` | Agents, History, Storage, the ⌘K palette. |
| `*Analysis.swift` | The summary strip and "Worth knowing" notes for each screen. Pure functions, unit-tested. |
| `Frameworks.swift`, `Logos.swift` | Naming a server by its framework or service, with its logo. |
| `GlassWindows.swift` | The About and Software Update windows. |
| `Settings.swift` | Settings: General, Widgets, Modules, Integrations, Data. |
| `WidgetFeed.swift` | Writes the widgets' summary (`widget.json` and logos) and asks WidgetKit to reload when it changes. |
| `Stores.swift`, `DevStores.swift` | Observable stores per feature. |
| `E2E.swift` | The end-to-end test harness (debug builds only). |

## Widgets

`Sources/Widgets` is a WidgetKit extension, bundled as `Devtop.app/Contents/PlugIns/DevtopWidgets.appex` by `scripts/bundle.sh`. It is built by SwiftPM and linked like an Xcode app extension (`-application-extension`, entry point `_NSExtensionMain`). Without a team ID there is no App Group, so the app writes `~/Library/Application Support/Devtop/widget.json` (`WidgetSnapshot` in the engine) and the sandboxed extension reads it through a read-only exception for that folder (`Resources/Widgets.entitlements`). Widgets use a solid background: macOS redraws its standard glass widget background in ways that left them pale and unreadable when the desktop was dimmed. `scripts/render-widgets.swift` draws every widget and size with demo data, for checking the design and for the website.

## Design system

`Sources/App/DesignSystem.swift` holds the components every screen uses, so the same kind of thing always looks and behaves the same way:

- Layout: `Screen`, `ScreenBar`, `ScreenNote`, `Block` (titled section), `CardGrid`, `SummaryFigure` (one figure in a summary strip), `Metrics` (spacing).
- Cards: `.card()`, `CardHeader`, `CardActions`, `InfoRow`, `ProcessLine`, `KeyValue`, `Notice`.
- Controls: `IconButton`, `.primaryAction()`, `.secondaryAction()`, `TextInput`, `MenuPicker`, `GlassSegments`, `Pill`, `Dot`, `Tone`.
- Panels: `SheetFrame`, `InspectorHeader`, `InspectorSection`, `.glassSurface()`, `Empty`.
- Motion: `Motion` (every animation: `.screen` for changing screens, `.content` for data arriving, `follow` for the sidebar highlight), `Loading` (the one loading state, shown only after `Motion.loadingDelay`), `.fadesBetweenStates()` (loading, empty and content fade into each other). Screens don't define their own animations or transitions; the exceptions are deliberate (sidebar groups slide open with `Motion.reveal`, the Sessions timeline zooms with `Motion.zoom`). Nothing bounces, and Reduce Motion is respected. Live figures ease with `Motion.value`; the layer-drawn charts (`SparkView`, `GaugeView`, `CoreBarsView`) animate themselves and check `Motion.reduced`, because SwiftUI's environment doesn't reach them.

Liquid Glass is used throughout: the system draws it for the sidebar, toolbar and controls, and Devtop adds it to cards, sheets, Settings and the palette, all over one backdrop (`Backdrop`). Cards are untinted glass, and how frosted they are is a setting. Every glass API falls back to materials before macOS 26.

`scripts/stamp-sdk.sh` records the real SDK version in the built binary. SwiftPM records the deployment target instead, which makes macOS 26+ show the old design.

## Performance rules

- Nothing heavy on the main thread; sampling runs on a serial utility queue.
- Screens observe only the stores they show. Live numbers live in `Live`, separate from `Model`.
- Work that costs anything belongs in a module, runs only while needed, and stops when its screen closes (for example, `nettop` runs only while Network is open).

## Tests

- `swift test`: engine unit tests, including real processes, git repositories and SQLite, and `DevtopUITests` for the screen analyses and framework names.
- `scripts/e2e.sh`: drives the real app window (debug build) with a stand-in Docker engine. It only touches processes it starts.
