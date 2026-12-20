# Contributing to Devtop

Thanks for helping. Devtop is a small, native Mac app, and every contribution, from a typo fix to a new module, makes it better.

## Ways to help

- **Share an idea.** Start a thread in [Discussions › Ideas](https://github.com/islandboymv/devtop/discussions/categories/ideas). Upvote the ideas you want most; it helps decide what comes next.
- **Report a bug.** [Open an issue](https://github.com/islandboymv/devtop/issues/new/choose) with your macOS version, Mac model and steps to reproduce.
- **Improve the docs.** If something confused you, it will confuse others.
- **Write code.** Pick an issue labelled `good first issue` or `help wanted`, or one from the [roadmap](docs/ROADMAP.md). For anything larger than a small fix, say so in an issue or discussion first so we can agree on the approach.

## Setting up

You need macOS 14 or later and Xcode 16 or later.

```sh
git clone https://github.com/islandboymv/devtop.git
cd devtop
swift build                 # app, CLI and engine
swift test --parallel       # unit tests, each in its own process (about 35 s instead of 80)
scripts/bundle.sh           # builds dist/Devtop.app
open dist/Devtop.app
```

`scripts/dev.sh` rebuilds and reopens the app whenever a source file changes.

**Demo mode** runs the app on sample data, so you can work on screens without the right tools installed, and take screenshots without showing your own projects:

```sh
"$(swift build --show-bin-path)/DevtopApp"
```

A build run straight from the source tree always opens on sample data, so it can't change your own projects. Set `DEVTOP_CHECK=1` to run it on your real ones.

You can also open `Package.swift` in Xcode. The `DevtopApp` scheme runs the app; it isn't bundled there, so notifications and Open at Login won't work in that mode.

## Before you open a pull request

1. `swift test --parallel` passes. A test that changes shared settings (UserDefaults, files in Application Support) uses its own copy, since tests run side by side.
2. For UI changes, run the end-to-end suite: `scripts/e2e.sh`. It drives the real window for about 10 minutes. It only starts and stops processes it creates itself, on ports 8192–8199, and uses a stand-in Docker engine.
3. Use the shared components in `Sources/App/DesignSystem.swift` (cards, headers, tags, icon buttons, notices) rather than styling views by hand; `DesignRulesTests` fails otherwise. If a part is missing, add it there. See [docs/architecture.md](docs/architecture.md#design-system).
4. Keep CPU low. Anything that runs every refresh must be cheap; heavier work belongs in a module, off the main thread, and only while its screen is visible. Say in the pull request if you measured it.
5. Respect privacy: never read environment variables or send data off the Mac. See [docs/privacy.md](docs/privacy.md).
6. Keep pull requests focused, one change each, and describe what you tested.

## How changes land

- `main` is always releasable. Nobody pushes to it directly, maintainers included: every change, however small, arrives through a pull request from a branch named for the work (`tool-quality`, `fix-domain-cert`).
- CI runs on every pull request, and a pull request merges only when it passes.
- Pull requests are squash-merged. The pull request's title becomes the commit's title, so keep it short (under 72 characters) and put the detail in its description.
- User-visible changes go under `## [Unreleased]` in `CHANGELOG.md`. Releases are cut from `main` on a regular schedule, not after every merge.

## Adding a module

New integrations, such as a tool, a runtime or a service, should usually be a module so people who don't use them pay nothing. [docs/modules.md](docs/modules.md) walks through it.

## Style

- Swift 5.10, standard `swift-format` style, 4-space indents.
- Comments explain *why*, not *what*.
- UI text is plain English, sentence case, no jargon. Say what happened and what to do.
- Name things for what they are (`StackRunner`, not `Manager`).

## Code of conduct

Be kind. This project follows the [Contributor Covenant](CODE_OF_CONDUCT.md).

## Licence

By contributing you agree that your contributions are released under the [MIT licence](LICENSE).
