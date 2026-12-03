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

![Devtop tour: Overview, Stacks, Agents, the port registry and History, then the ⌘K palette finding what's on port 4000](docs/images/demo.gif)

<table>
<tr><td><img src="docs/images/stacks.png" alt="Stacks"><br><b>Stacks</b>: start a whole project with one click</td><td><img src="docs/images/agents.png" alt="Agents"><br><b>Agents</b>: sessions, timelines and leftovers</td></tr>
<tr><td><img src="docs/images/services.png" alt="Port registry"><br><b>Port registry</b>: your PORTS.md as a live board</td><td><img src="docs/images/history.png" alt="History"><br><b>History</b>: usage, build and response times</td></tr>
</table>

<sub>Screenshots use Devtop's built-in demo data.</sub>

## What it does

**Always on**
- **Overview**: CPU, memory, network and disk at a glance, every running dev server as a card, projects ranked by memory, and things worth a look.
- **Ports**: every listening port, who owns it, and whether other machines on your network can reach it. Tunnels (ngrok, cloudflared, Expose, localtunnel) are flagged with their public URL.
- **Projects**: processes grouped by the project folder they run from, with git status and one-click stop.
- **Processes and Process Tree**: fast native tables with search such as `port:3000 project:shop cpu>20 mem>500`.
- **Diagnose** (⇧⌘D): a 10-second check that explains in plain language why your Mac feels slow.
- **Command palette** (⌘K), also from anywhere with **⌃⌥Space**. Type `3000` to see what's on port 3000.

**Modules you can switch on or off**

| Module | What it adds |
|---|---|
| Stacks | Start and stop everything a project needs with one click. Suggested from `package.json`, Laravel, `Procfile` and compose files. Output goes to log files. |
| Port registry | Reads a `PORTS.md` saying which project owns which port, warns about clashes, and shows a live board. [Format](docs/port-registry.md) |
| Coding agents | Terminal coding agents such as Codex, Gemini CLI, Aider and others: what each session started, a timeline, and anything left running after it ended, marked idle once it has done no work for 10 minutes. |
| Docker | Containers by compose project, with usage, logs, start, stop and restart. Docker Desktop, OrbStack and Colima. |
| Databases | PostgreSQL, MySQL and Redis servers, their sizes and which projects use them. Starts and stops DBngin servers. |
| Homebrew services | Services started with `brew services` (PostgreSQL, Redis, nginx…): state, memory, ports and logs, with start, stop and restart. |
| Laravel Herd | Herd sites, HTTPS status, PHP version and logs. |
| Local model servers | Models Ollama has loaded and the memory each holds, with a button to unload one. |
| Network | Traffic per process and the hosts each process talks to. |
| History | CPU and memory per project for 30 days, build and test times, and response times for servers you watch. |
| Alerts | Processes stuck at high CPU, and memory that keeps climbing. |
| Storage | What developer caches use, and what is safe to clean. |
| Git status | Branch and changed files for each project. |

A module that is off has no screen and does **no background work**. You pick yours on first launch and can change them any time in **Settings › Modules**. See [docs/modules.md](docs/modules.md).

**Command-line tool**

```sh
devtop who 3000        # what is listening on port 3000
devtop stop 3000       # stop it (asks first)
devtop free 4000       # next free port, skipping registered ones
devtop agents --json   # running coding agents, for scripts
```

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

Needs Xcode 16 or later (macOS 26+ shows the Liquid Glass design).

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

[MIT](LICENSE) © 2026 Mifzaal Abdul Bari (islandboymv) and Devtop contributors. Devtop includes [Sparkle](https://sparkle-project.org) for updates; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Devtop is not affiliated with Apple.
