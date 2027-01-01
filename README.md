<div align="center">

<img src="Resources/icon-256.png" width="128" alt="Devtop icon">

# Devtop

**Press Start, and your whole project runs.**

Devtop is a free, native Mac app for local development. It runs your projects, gives them real addresses, and keeps their logs, email, databases, tests and git in one place. Your coding agent can use all of it too, through a built-in MCP server.

[![CI](https://github.com/islandboymv/devtop/actions/workflows/ci.yml/badge.svg)](https://github.com/islandboymv/devtop/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
<a href="https://alternativeto.net/software/devtop/about/?utm_source=badge&utm_medium=referral"><img src="https://alternativeto.net/static/badges/badge-compact-color.svg" height="20" alt="Devtop on AlternativeTo"></a>
[![Indexed on TensorBlock MCP Index](https://mcp-index.tensorblock.co/v1/servers/github-islandboymv-devtop-03512b85/badge.svg)](https://www.tensorblock.co/mcp/servers/github-islandboymv-devtop-03512b85)
[![Run with Devtop](https://devtop.islandboy.xyz/badge/run-with-devtop.svg)](https://devtop.islandboy.xyz/run?repo=https://github.com/islandboymv/devtop)

[Website](https://devtop.islandboy.xyz/) · [Install](#install) · [For coding agents](#for-coding-agents) · [Docs](#docs) · [中文](README.zh-CN.md)

</div>

![Devtop's Projects page: seven projects with their status, memory, branch and buttons to start, stop or open them](docs/images/projects.png)

<sub>Screenshots use Devtop's built-in sample data.</sub>

## Who it's for

Developers who run things locally on a Mac, and most of all if:

- **You keep several projects.** Each starts the way you left it, on its own port.
- **Your app is more than one server.** The site, the API, the queue and the database start in the right order and stop together.
- **You work with coding agents.** They use the same projects, ports and logs as you, and you see what each one started and left running.

It works with what you already have: Next.js, Nuxt, SvelteKit, Astro, React, Vue, Expo, Laravel, Symfony, Rails, Django, FastAPI, Express, NestJS, Go and more. Docker, Laravel Herd, DBngin and Homebrew services show up beside your projects.

## What it answers

| You ask | Devtop |
|---|---|
| **What is running?** | Every project with its parts, processor and memory use, branch and problems. Start, stop or restart one with a click, or type its first letters in ⌘K. |
| **Where do I open it?** | At `https://shop.test` instead of `localhost:4000`, with a certificate your browser trusts. [Local domains](docs/local-domains.md) work beside Herd, Valet and Caddy. Share one on a public link when someone else needs to see it. |
| **Why did it stop?** | A notification with the last lines of its log, one searchable log for all its parts, and the likely cause. |
| **Did the email go out?** | Devtop catches the mail your projects send, shows it as desktop or phone, and checks it against real mail apps. |
| **What broke?** | Test results with the file and line of each failure, for Laravel, Pest, PHPUnit, Vitest, Jest, pytest, Go, Cargo and Swift. |
| **Which database is that?** | PostgreSQL, MySQL, MariaDB and Redis of any version, side by side, with the projects that use them. Back up, restore, or take a snapshot for each branch. |
| **What haven't I pushed?** | Commit, pull and push every repository from one page, monorepos included, and follow GitHub Actions afterwards. |
| **Who has port 3000?** | One list of every port, running or reserved, so two projects never fight over one. |
| **Why is my Mac slow?** | Diagnose explains it in plain words. Usage by project, 30 days of history, network traffic and caches that are safe to clear. |

<table>
<tr><td><img src="docs/images/project.png" alt="A project's page in Devtop: its parts, ports, health checks and recent runs" width="1600" height="1050"><br><b>A project</b>: its parts, runs, health and everything at a glance</td><td><img src="docs/images/domains.png" alt="Devtop's Domains screen: shop.test, api.test and other local addresses, each with HTTPS and its status" width="1600" height="1050"><br><b>Domains</b>: a real address with HTTPS for each project</td></tr>
<tr><td><img src="docs/images/mail.png" alt="Devtop's Mail screen: a caught order confirmation email with its sender and subject" width="1600" height="1050"><br><b>Mail</b>: every email your projects send, caught and checked</td><td><img src="docs/images/services.png" alt="Devtop's Services screen: PostgreSQL, MySQL and Redis servers and the projects using them" width="1600" height="1050"><br><b>Services</b>: databases, and the projects that use them</td></tr>
</table>

Also in the app: scheduled tasks, PHP `dump()` and Xdebug without setup, SSH servers and tunnels, desktop widgets, and a menu bar panel. Most of it is made of [modules](docs/modules.md): one that is off has no screen and does no background work.

## For coding agents

An agent can read your code, but not what happens when it runs. Devtop's MCP server gives it 45 tools for that. Open **Agents**, click **Connect** beside Claude Code, Claude Desktop, Codex, Cursor, Gemini CLI, Windsurf or VS Code, and ask:

> Start the shop and check that sign-up works.

```text
start_project shop        database, api, queue and web are running, at https://shop.test
wait_for_problem shop     no crash and no new errors
wait_for_mail "Welcome"   caught "Welcome to the shop", with its confirmation link
```

Database queries are read-only, it can't stop Docker, and your agent's own settings decide what it asks you first. When something crashes, **Fix with Agent** hands over the log and shows every file that changed, with one click to undo.

In Claude Code you can also add Devtop as a plugin, which brings the MCP server and the skill together (use it instead of **Connect**, not as well):

```text
/plugin install devtop --marketplace islandboymv/devtop
```

[All 45 tools, and how to connect any other MCP client](docs/mcp.md)

[![Devtop MCP server on Glama](https://glama.ai/mcp/servers/islandboymv/devtop/badges/score.svg)](https://glama.ai/mcp/servers/islandboymv/devtop) Devtop's MCP server is also listed on [Glama](https://glama.ai/mcp/servers/islandboymv/devtop), where you can browse its tools and quality score.

## In the terminal

```sh
devtop start shop      # start a project, or one part of it
devtop logs shop -f    # every part's output together
devtop open shop       # open it in the browser
devtop who 3000        # what is on port 3000
devtop free 4000       # the next free port
devtop mcp             # the MCP server, over stdio
devtop skill           # the skill that tells agents to work through Devtop (install puts it in Claude Code and Codex)
```

## Light and private

Devtop is written in Swift and reads process data straight from the kernel. On an M1 Pro, version 1.0 with its window open used about **2% of one processor core and 80 MB of memory**. Run [`scripts/perf.sh`](scripts/perf.sh) to measure it on your Mac.

There is no account and no telemetry. Devtop never reads other processes' environment variables. It goes online for things you start, to check your projects' CI/CD and package advisories, and once a day to look for an update. [What it reads and stores](docs/privacy.md).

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

## Docs

- [Installing and updating](docs/install.md)
- [Coding agents and MCP](docs/mcp.md)
- [Local domains and HTTPS](docs/local-domains.md)
- [The port list](docs/port-registry.md)
- [Modules](docs/modules.md)
- [Privacy](docs/privacy.md)
- [Architecture](docs/architecture.md), for contributors

## Contributing

Ideas, bug reports and pull requests are all welcome.

- 💡 **Ideas and questions**: [Discussions](https://github.com/islandboymv/devtop/discussions)
- 🐛 **Bugs**: [open an issue](https://github.com/islandboymv/devtop/issues/new/choose)
- 🛠 **Code**: read [CONTRIBUTING.md](CONTRIBUTING.md) and [docs/architecture.md](docs/architecture.md). Issues labelled `good first issue` are a good place to start.

The [roadmap](docs/ROADMAP.md) lists what's planned and where help is most useful.

## Contributors

Devtop's MVPs: they saw something it could do better, and sent the code.

<table><tr>
<td align="center" valign="top" width="20%"><a href="https://github.com/guirbmuller"><img src="site/people/guirbmuller.jpg" width="96" height="96" alt="guirbmuller"><br><b>guirbmuller</b></a><br><a href="https://github.com/islandboymv/devtop/pull/40"><sub>Port lists that say what they kept</sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/joencrypts"><img src="site/people/joencrypts.jpg" width="96" height="96" alt="joencrypts"><br><b>joencrypts</b></a><br><a href="https://github.com/islandboymv/devtop/pull/38"><sub>Folders to ignore when restarting on code changes</sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/peakaton"><img src="site/people/peakaton.jpg" width="96" height="96" alt="peakaton"><br><b>peakaton</b></a><br><a href="https://github.com/islandboymv/devtop/pull/41"><sub>Restart on code changes, set in <code>.devtop.yaml</code></sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/Jalmusta"><img src="site/people/Jalmusta.jpg" width="96" height="96" alt="Jalmusta"><br><b>Jalmusta</b></a><br><a href="https://github.com/islandboymv/devtop/pull/33"><sub>Sidekiq workers for Rails apps</sub></a></td>
<td align="center" valign="top" width="20%"><a href="https://github.com/wilsonccccc"><img src="site/people/wilsonccccc.jpg" width="96" height="96" alt="wilsonccccc"><br><b>wilsonccccc</b></a><br><a href="https://github.com/islandboymv/devtop/pull/22"><sub>Devtop’s listing badge in the MCP Index</sub></a></td>
</tr></table>

Ideas from David Balbino and Jan Sytze Heegstra became features too, and local domains grew out of LocalDock by Aseel Shareef. Want to join them? Start with [Contributing](#contributing).

## Support Devtop

Devtop is free and open source. If it saves you time, star the repository, tell a friend, or [report what could be better](https://github.com/islandboymv/devtop/issues). Ideas are welcome in [Discussions](https://github.com/islandboymv/devtop/discussions).

## License

[MIT](LICENSE) © 2026 Mifzaal Abdul Bari (islandboymv) and Devtop contributors. Local domains are based on LocalDock by Aseel Shareef. Devtop includes [Sparkle](https://sparkle-project.org) for updates and Apple's SwiftNIO packages for local domains; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Devtop is not affiliated with Apple.
