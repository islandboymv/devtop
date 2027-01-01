# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.5] – 2027-01-01

### Added
- **Importing a port list says what it kept.** When the list you import, or a backup you restore, gives a port to someone else than your own list does, Devtop keeps yours and now tells you which ports those are. `devtop registry import` says it too. Thanks to guirbmuller for adding it.
- **`restart_on_change` in `.devtop.yaml`.** Set `restart_on_change: true` on an app, such as a queue worker, and Devtop saves it with **Restart on code changes** switched on when you add the project. Thanks to peakaton for adding it.
- **Ignore extra folders when restarting on code changes.** Set `watch_ignore` on a part with `add_project` or `update_project` so files written by tests or other tools don't restart it. Use paths relative to the part's folder, or `[]` to clear the list. Thanks to joencrypts for adding it.

### Changed
- **Less work at every refresh, and quicker typing in ⌘K.** Devtop reads the command line of every process to tell its own checks from your projects, and now does it about 30 times faster.

## [1.0.4] – 2026-12-31

### Added
- **A Sidekiq worker for Rails apps.** When you add a Rails project without a `Procfile` and its Gemfile has `sidekiq`, Devtop now suggests a `worker` part that runs `bundle exec sidekiq` beside the web server. Before, background jobs waited in Redis forever. Thanks to Jalmusta for adding it.
- **Run with Devtop button.** Put a button in your project's README, and anyone with Devtop can clone the repository and add it in two clicks: Devtop shows the repository and the folder it would use, clones only when you click **Clone and Add**, then shows the parts it found (from your `.devtop.yaml`, or worked out from the code) to check and save. Nothing starts until you press Start. Repositories on GitHub, GitLab and Bitbucket work, by their https address. The snippet is on the website: [A Run with Devtop button](https://devtop.islandboy.xyz/guides/run-with-devtop-button).

### Changed
- **Safer updates.** Sparkle, which installs Devtop's updates, is now 2.11.1, with fixes to how it handles memory when it applies an update.
- **The guide for coding agents lists every field `update_project` takes.** Thanks to guirbmuller for writing it.

### Fixed
- **A push that only needs a pull first says so.** When a commit's hash or a folder's name happened to contain 403, Devtop said the remote didn't accept the sign-in.

## [1.0.3] – 2026-12-23

### Security
- **Links can no longer start or stop your projects without asking.** Any web page could open a `devtop://start`, `devtop://stop` or `devtop://visit` link and act on a saved project. Devtop's widgets, command-line tool and MCP server now add a key that only programs on your Mac can read; a link without it asks you first.

### Changed
- **Clearer tools for coding agents.** Each of Devtop's 45 MCP tools now has a readable title, every argument is described, and tools that overlap say which one to use instead (for example `read_logs` points to `wait_for_problem`, `list_ports` to `port_owner`). Their hints are more accurate too: `ci_status`, `read_ci_log` and `project_health` say they reach the network, `run_tests` is no longer marked read only, and starting a project or adding a domain is no longer marked destructive.

### Fixed
- **The MCP helper no longer keeps using more memory.** While a coding agent was connected, `devtop mcp` held on to a little memory each time it checked a project's logs, and could reach several gigabytes after a day or two.
- **A queue worker that fails a job is now a problem.** Laravel's `queue:work` keeps running when a job throws and only prints `… FAIL`, so Devtop missed it. Those lines (and the older `Failed:` form) now count as errors, and `wait_for_problem` returns with "A queue job failed: App\Jobs\SendInvoice".

## [1.0.2] – 2026-12-20

### Added
- **Restart on code changes.** A Laravel queue worker can now run `queue:work`, which boots the app once and is much faster than `queue:listen`, and Devtop restarts it whenever you change a file in the app, so jobs never run old code. Tick **Restart on code changes** beside the queue worker on the project's page. Horizon and other workers can use it too, and coding agents can turn it on with `update_project` (`restart_on_change`). Changes in vendor, node_modules, storage, logs and builds don't count. Thanks to David Balbino for the idea.

## [1.0.1] – 2026-12-19

### Fixed
- After Devtop updates, its local domains service now restarts on the new version. Before, the copy from before the update kept running until you logged out.

## [1.0.0] – 2026-12-19

Devtop started as a better Activity Monitor for developers. With 1.0 it runs your projects for you: press Start, and the web server, API, queue and database come up together, each at its own HTTPS address.

### Highlights
- **Your coding agent can use it too.** Claude Code, Codex, Cursor and other agents can start your projects, read the logs and hear about a crash the moment it happens.
- **A page for every project.** Its ports, addresses, logs, tests, mail, Git and CI in one place.
- **Real addresses.** `https://shop.test` instead of `localhost:3000`, with certificates your browser trusts. This is LocalDock by Aseel Shareef, now part of Devtop.
- **Mail stays on your Mac.** Every email your app sends lands in Devtop's inbox, with a check of how it will look in real mail apps.
- **Your ports in one list.** Devtop picks a free port for each new project and keeps it, so two projects never fight over 3000.
- **Desktop widgets and a new menu bar panel**, so you can see what's running without opening the window.
- **A calmer, clearer design**, in light or dark.

### Also new
- Group your projects into categories, drag them into any order and hide the ones you rarely open.
- Share a project through a temporary public link, or several at once.
- A Tests tab that shows progress while tests run, for Laravel, Pest, Vitest, Jest, pytest, Go, Cargo and Swift.
- A notification when a server crashes, with Restart right in it.
- A short setup when you first open Devtop, and What's New after each update.
- Better detection of Python, Laravel, Next.js and monorepo projects.

Plenty of smaller fixes too. Thanks to everyone who tried the 0.5 releases and said what was missing.

## [0.5.9] – 2026-12-04

### Added
- After an update, Overview says once which version you now have, with links to what's new and to star the project.

### Changed
- **One Liquid Glass design throughout (macOS 26 and later).** Cards, buttons, text fields and menus are glass over a soft colour backdrop, and every screen uses the same components: one capsule shape and height for all text buttons, one text field, one menu picker and switches for on/off settings. macOS 14 and 15 get the same layout with materials.

## [0.5.8] – 2026-12-03

### Added
- **Local domains on ports.** Server cards, the Ports table and a new Domains sheet show which local names reach each port (`shop.local`, `mail.test`…), read from the hosts file, Herd and Valet proxies, Caddy (its admin API or caddy-docker-proxy labels) and Traefik (its API or Docker labels). A name this Mac doesn't resolve yet is flagged.
- **Add a domain to a port.** Devtop adds the name to `/etc/hosts` (macOS asks for your password) and, when Caddy's admin API is running, a route to the port. For proxies that route by Docker labels it gives the exact labels to paste into the compose file. Devtop only ever removes hosts lines and routes it added itself.

### Changed
- History: the time range is a glass capsule like the toolbar, and charts fade to a new range once its data has loaded instead of jumping.
- Agents: the session chart is one aligned list: each session's name and times, its bar on a clock-time axis ending at "now", then working time, length, processes and ports.

### Fixed
- Agents: a session outside any project is named after the folder it was started in, as terminals name their tabs, instead of "No project". Ended sessions in the chart get the same name from their log.
- Agents: helper processes of coding agents (a browser extension's native host, an MCP server) are no longer listed as sessions.

## [0.5.7] – 2026-12-03

### Added
- **Homebrew services** module: everything `brew services` manages (PostgreSQL, Redis, nginx and others) with its state, CPU, memory, ports and logs, and Start, Stop (with a confirmation) and Restart. Services started with sudo are shown but left alone. brew runs only while the screen is open. Closes #8.
- **Local model servers** module: Overview lists the models Ollama has loaded, with the memory each holds and when it unloads, and an eject button to unload one straight away. Ollama's own API is asked only while it runs and Overview is open. Closes #3.
- The `devtop` command-line tool on its own: `brew install islandboymv/tap/devtop-cli`. Releases include `devtop-cli-<version>.tar.gz`.
- Guides on the website: fixing "port already in use", finding forgotten dev servers, and finding the project behind a process.

### Fixed
- Coding agents: a session started outside a project (from the home folder, say) is named after the project its processes run in, instead of "No project". Its folder buttons open that project.
- Coding agents: the "Sessions, last 24 hours" chart covers the last 24 hours. A session running for days starts at the left edge instead of stretching the axis, and start times from earlier days show the date.

## [0.5.6] – 2026-12-02

### Added
- Coding agents: a process left running after its session ended is marked **idle** once it has done no CPU or disk work for 10 minutes, with how long it has been idle, so you can tell what is safe to stop. Thanks to Jan Sytze Heegstra for the idea.
- A Chinese README ([README.zh-CN.md](README.zh-CN.md)).
- `scripts/perf.sh` measures Devtop's own CPU and memory; the README's figures come from it.

## [0.5.5] – 2026-12-01

### Changed
- The disk image opens in a designed window: drag Devtop onto Applications along the arrow, with first-launch help underneath. Made with dmgbuild; the background is drawn by `scripts/make-dmg-background.swift`.

## [0.5.4] – 2026-11-30

### Added
- Tunnels: ngrok, Cloudflare Tunnel (cloudflared), Expose and localtunnel are recognised. Overview warns which local port is public and at what address, and the server card shows a Public badge with a button to copy the URL. Public addresses come from ngrok's and cloudflared's local APIs on 127.0.0.1, or from the command line ([#4](https://github.com/islandboymv/devtop/issues/4)).

## [0.5.3] – 2026-11-30

### Added
- Third-party notices: Sparkle's licence now ships inside the app and in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md), and the About window credits it.

### Changed
- The copyright notice names the author: Mifzaal Abdul Bari (islandboymv) and Devtop contributors.

## [0.5.2] – 2026-11-29

### Added
- A Help menu with links to the website, the GitHub repository, bug reports and Discussions.
- Settings › General shows the version, with links to star Devtop on GitHub, report an issue or share an idea.

## [0.5.1] – 2026-11-29

### Added
- A demo tour in the README and on the website, recorded from demo mode.
- Release builds can be signed with a Developer ID and notarised by Apple once the project has one ([docs/signing.md](docs/signing.md)).

### Changed
- The website moved to https://devtop.islandboy.xyz/. Update checks use the new address; the old one redirects.
- The scripted demo tour is shorter and ends on the ⌘K palette.
- Roadmap updated: Homebrew, automatic updates and demo mode are done.

## [0.5.0] – 2026-11-28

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
