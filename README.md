<div align="center">

<img src="Resources/icon-256.png" width="128" alt="Devtop icon">

# Devtop

**htop for developers, as a native Mac app.**
See every dev server, port, project, container, database and coding agent on your Mac, and start, stop or fix them in one place.

[![CI](https://github.com/islandboymv/devtop/actions/workflows/ci.yml/badge.svg)](https://github.com/islandboymv/devtop/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
[![Sponsor](https://img.shields.io/badge/sponsor-%E2%9D%A4-pink)](https://github.com/sponsors/islandboymv)
<a href="https://alternativeto.net/software/devtop/about/?utm_source=badge&utm_medium=referral"><img src="https://alternativeto.net/static/badges/badge-compact-color.svg" height="20" alt="Devtop on AlternativeTo"></a>

[Website](https://devtop.islandboy.xyz/) · [中文](README.zh-CN.md) · [Screenshots](#what-it-does) · [Install](#install) · [Contribute](#contributing)

</div>

---

Activity Monitor tells you a process called `node` is using 4 GB. Devtop tells you it's **your shop project's Next dev server on port 4002, started two hours ago by a coding agent you forgot about**, and gives you a button to stop it.

![Devtop tour: Overview, Projects, Agents, Servers and History, then the ⌘K palette finding what's on port 4000](docs/images/demo.gif)

<table>
<tr><td><img src="docs/images/projects.png" alt="Projects"><br><b>Projects</b>: each running project with its usage, and stacks to start</td><td><img src="docs/images/agents.png" alt="Agents"><br><b>Agents</b>: what each coding agent started and left running</td></tr>
<tr><td><img src="docs/images/servers.png" alt="Servers"><br><b>Servers</b>: ports, containers, Herd sites and the port registry</td><td><img src="docs/images/services.png" alt="Services"><br><b>Services</b>: databases and Homebrew services, and who uses them</td></tr>
</table>

<sub>Screenshots use Devtop's built-in demo data.</sub>

## What it does

Most screens open with a summary strip and notes worth knowing. **Overview** brings it all together: CPU, memory, network and disk, every dev server as a card, and things worth a look.

**Work**
- **Projects**: each running project with CPU and memory, ports, git status, coding agents and notes such as memory above its normal. Saved **stacks** start a whole project with one click, or when you log in; suggested from `package.json`, Laravel, Go, Rails, `Procfile`, compose files and a project's own `.devtop.yaml`. Stacks can keep other environments, including Kubernetes port-forwards.
- **Agents**: terminal coding agents such as Codex, Gemini CLI and Aider: what each session started, a timeline, and anything left running after it ended.

**Running**
- **Servers**: every listening port and who owns it, whether your network can reach it, and public tunnels (ngrok, cloudflared, Expose, localtunnel). Docker containers, Laravel Herd sites and your `PORTS.md` [port registry](docs/port-registry.md) are here too.
- **Domains**: real addresses for your projects, such as `https://shop.test` instead of `localhost:4000`, with HTTPS that Safari and Chrome trust. Wildcards, paths to other ports, WebSockets, any target (a container, your network, a staging server) and a live request log. Works beside Herd, Valet and Caddy. See [docs/local-domains.md](docs/local-domains.md).
- **Services**: new database servers of any PostgreSQL, MySQL, MariaDB or Redis version, side by side on their own ports; servers from DBngin, Homebrew or started by hand; their sizes and which projects use them; and other `brew services` with start, stop, restart and logs.

**This Mac**
- **Network**: traffic per process, your projects and agents first, and who each one talks to.
- **Storage**: developer caches and project folders, and what is safe to clean.
- **History**: CPU and memory per project for 30 days, build and test times, and response times for servers you watch.
- **Processes**: a fast list or tree with search such as `port:3000 project:shop cpu>20 mem>500`.

**Widgets** put your servers, projects, coding agents, CPU and memory, and anything worth a look on the desktop, in every size; click one to jump to it in Devtop.

**Diagnose** (⇧⌘D) explains in plain language why your Mac feels slow. The **command palette** (⌘K, or **⌃⌥Space** from anywhere) starts, opens or finds anything: type a project's first letters and press Return to start it and open it when it's ready, or `3000` to see what's on port 3000.

**Modules.** Overview, Projects, Servers, Processes and Diagnose are always on. Everything else is a module: stacks, local domains, coding agents, Git, the port registry, Docker, Laravel Herd, databases, Homebrew services, local model servers (Ollama), network, history, storage and alerts. A module that is off has no screen and does **no background work**. Pick yours on first launch or in **Settings › Modules**. See [docs/modules.md](docs/modules.md).

**Command-line tool**

```sh
devtop who 3000        # what is listening on port 3000
devtop stop 3000       # stop it (asks first)
devtop free 4000       # next free port, skipping registered ones
devtop agents --json   # running coding agents, for scripts
devtop domains add shop.test 4000   # https://shop.test for port 4000
devtop mcp             # Devtop's tools for coding agents (MCP over stdio)
```

**Hand a problem to an agent.** When a part crashes, **Fix with Agent** gives Claude Code, Codex, Gemini CLI or OpenCode the log and the project, shows each step, then lists every file it changed with the diff. Keep the changes or undo them in one click.

**PHP, without the setup.** `dump()` lands on the project's Dumps tab with the request and line it came from; Xdebug switches on for one part at a time from its ⋯ menu. Neither changes a file in the project.

**Tasks, servers and backups.** Scheduled tasks on each project's Jobs tab (with catch-up after sleep and the output of every run), your servers (how each is doing, its logs and tunnels to its databases, next to the project deployed there), and one file with all your settings for another Mac.

**Git without leaving.** Every project has a Git tab: see what changed, commit the files you tick, pull, push and switch branches, also when its folder holds several repositories or is one app of a monorepo. After a pull, Devtop lists the packages, migrations and settings the project now needs. The CI/CD page shows GitHub Actions runs, with the log of what failed. The Git screen shows every repository with work not committed or pushed.

**Coding agents run your projects.** On **Agents**, connect Claude Code, Codex, Cursor, Gemini CLI, Windsurf or VS Code to Devtop in one click. They can then start and stop your saved projects, read their logs, find problems, pick a free port from your registry, read the mail your projects send and save a git checkpoint, the way you set things up in Devtop. Each app asks you before anything that changes something.

## Fast and light

Devtop reads process data straight from the kernel (`libproc`, `sysctl`) instead of running `ps` or `lsof` on every refresh, and draws its big tables with AppKit. When its window is hidden it samples less often and skips the full process list.

Measured with [`scripts/perf.sh`](scripts/perf.sh) on an M1 Pro running a normal day's work, with the default 2-second refresh:

| State | CPU (share of one core) | Memory |
|---|---|---|
| Window in front | about 1.8% | about 105 MB |
| In the background, menu bar on | about 0.9% | about 115 MB |

Run `scripts/perf.sh` on your own Mac to check.

## Private by design

Everything stays on your Mac. Devtop reads process names, command lines and working folders, but **never environment variables**. From a project's `.env` it reads only database connection keys, never passwords. Nothing is sent anywhere. See [docs/privacy.md](docs/privacy.md).

## Install

With [Homebrew](https://brew.sh):

```sh
brew tap islandboymv/tap && brew trust islandboymv/tap
brew install --cask devtop
```

Or **[download the latest Devtop.dmg](https://github.com/islandboymv/devtop/releases/latest)**, open it and drag Devtop to Applications. Works on macOS 14 or later, Apple silicon and Intel.

Devtop isn't notarised by Apple yet, so the first time you open it macOS will stop it: click **Done**, then **System Settings › Privacy & Security › Open Anyway**. [Install guide](docs/install.md).

To put the command-line tool on your PATH, use **Settings › Integrations › Copy Install Command** (the Homebrew cask does this for you). Only want the command-line tool, without the app? `brew install islandboymv/tap/devtop-cli`.

**Try it with sample data:** `DEVTOP_DEMO=1 /Applications/Devtop.app/Contents/MacOS/Devtop` opens Devtop on a made-up Mac with a few projects. Nothing real is read, started or stopped.

### Build from source

Needs Xcode 16 or later.

```sh
git clone https://github.com/islandboymv/devtop.git
cd devtop
scripts/bundle.sh            # builds dist/Devtop.app
open dist/Devtop.app
```

## Contributing

Ideas, bug reports and pull requests are all welcome.

- 💡 **Ideas and questions**: [Discussions](https://github.com/islandboymv/devtop/discussions)
- 🐛 **Bugs**: [open an issue](https://github.com/islandboymv/devtop/issues/new/choose)
- 🛠 **Code**: read [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/architecture.md](docs/architecture.md). Issues labelled `good first issue` are a good place to start.

The [roadmap](docs/ROADMAP.md) lists what's planned and where help is most useful.

## Support Devtop

Devtop is free and open source. If it saves you time, you can support its development through [GitHub Sponsors](https://github.com/sponsors/islandboymv), monthly or one-off.

Sponsorship pays for an Apple Developer ID, so releases can be signed and notarised, and for time spent on the roadmap.

## License

[MIT](LICENSE) © 2026 Mifzaal Abdul Bari (islandboymv) and Devtop contributors. Local domains are based on [LocalDock](https://github.com/aseelsharyf/localdock) by Aseel Shareef. Devtop includes [Sparkle](https://sparkle-project.org) for updates and Apple's SwiftNIO packages for local domains; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Devtop is not affiliated with Apple.
