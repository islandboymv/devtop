# Modules

Devtop's core (Overview, Projects, Servers, Processes, Diagnose, the command palette) is always on. Everything else is a **module** that people switch on or off on first launch and in **Settings › Modules**, where modules are grouped like the sidebar:

| Group | Modules |
|---|---|
| Work | Stacks, Coding agents, Git, Port registry |
| Running | Local domains and HTTPS, Docker, Laravel Herd, Databases, Homebrew services, Local model servers, Simulators, Mail inbox, SSH servers |
| This Mac | Network per process, History, Storage and cleanup, Alerts |

Many modules add to a screen rather than having their own: Stacks to Projects; the port registry, Docker and Laravel Herd to Servers; Databases and Homebrew services to Services; local model servers and simulators to Overview.

A module that is off:
- has no sidebar entry or part of a screen, and no command-palette items,
- does **no background work**: no polling, no tracking, no files read,
- clears what it had loaded.

Modules for tools that aren't installed (Docker, Laravel Herd, Homebrew, Ollama, Xcode's simulators), and SSH without an `~/.ssh/config`, start off and say why.

## Adding a module

1. **Engine code** goes in `Sources/Engine`, with unit tests in `Tests/EngineTests`. Keep it free of UI.
2. **Register it** in `Sources/App/Modules.swift`: add a `case` to `Module` and fill in `title`, `short` (one line for the list), `summary` (the full description, shown on hover), `symbol`, `sections` and, if it needs an installed tool, `unavailable`. Add it to a group in `Module.groups`.
3. **Add its screen**, if it has one: a case in `Section` (`Sources/App/Model.swift`), a place in `Section.order` and in a `SidebarGroup`, and a view built from the components in `DesignSystem.swift`, with a summary strip and "Worth knowing" notes at the top. If it belongs on an existing screen, set `Section.mergedInto` instead and add a block to that screen.
4. **Guard its background work** with `Module.yourModule.isOn`. It is safe to call from any thread. Typical places:
   - per-refresh work: `Watchers.update` in `Sources/App/DevStores.swift`
   - main-thread follow-ups: `Model.sideTasks`
   - anything else: start it in the screen's `onAppear` or `.task` and stop it in `onDisappear`
5. **Clear its data when switched off** in `Model.modulesChanged()`.
6. **Test it**: unit tests for the engine part, and a check in `Sources/App/E2E.swift` that switching it off hides it and stops its work.

## Guidelines

- A module should cost nothing while off, and as little as possible while on but not visible.
- Read only what you need. Never read environment variables; if you read a config file, take only the keys you need and say so in the module's summary.
- Don't change anything on the user's Mac without a clear button and, for anything destructive, a confirmation.
