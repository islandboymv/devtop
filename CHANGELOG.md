# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [0.5.0] – Unreleased

First public release, as **Devtop**.

### Added
- Modules you can switch on or off, chosen on first launch and in Settings › Modules. A module that is off does no background work.
- Downloadable disk image for Apple silicon and Intel, with an install guide, and a Homebrew cask (`islandboymv/tap/devtop`).
- Automatic updates (Sparkle): Devtop checks once a day and installs new versions after you agree. Updates are signed, and anything without a valid signature is refused.
- Demo mode with sample data (`DEVTOP_DEMO=1`), and a project website.
- Native Liquid Glass design on macOS 26 and later, with a shared component library.
- Stacks, port registry board, databases (DBngin), Laravel Herd sites, network per process, log viewer, Diagnose, coding-agent timeline and leftovers, build and response-time history, cleanup suggestions, global shortcut (⌃⌥Space).
- Overview, Ports, Projects, Processes and Process Tree, Docker, History and Storage screens, a menu bar panel and the `devtop` command-line tool.

### Changed
- Renamed from the working name "Activity Monitor Plus". Settings and data move over automatically.
