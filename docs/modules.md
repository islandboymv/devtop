# Modules

Devtop's core (Overview, Ports, Projects, Processes, Process Tree, Diagnose, the command palette) is always on. Everything else is a **module** that people switch on or off on first launch and in **Settings › Modules**.

A module that is off:
- has no sidebar entry and no command-palette items,
- does **no background work**: no polling, no tracking, no files read,
- clears what it had loaded.

Modules for tools that aren't installed (Docker, Laravel Herd, a port registry) start off and say why.

## Adding a module

1. **Engine code** goes in `Sources/Engine`, with unit tests in `Tests/EngineTests`. Keep it free of UI.
2. **Register it** in `Sources/App/Modules.swift`: add a `case` to `Module` and fill in `title`, `summary`, `symbol`, `sections` and, if it needs an installed tool, `unavailable`.
3. **Add its screen**, if it has one: a case in `Section` (`Sources/App/Model.swift`), a place in `Section.order`, and a view built from the components in `DesignSystem.swift`.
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
