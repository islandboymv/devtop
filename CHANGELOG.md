# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [1.0.0] – 2026-12-07

Devtop 1.0: everything running on your Mac while you code, organised around your work, in one Liquid Glass window, and now on your desktop.

### Highlights
- **Desktop widgets.** Five widgets in every size: Devtop (CPU, memory, disk and network, with your servers and what's worth a look), Servers, Projects, Agents and Worth a Look. Click one to open that screen in Devtop.
- **Light, dark or the system's**, switched from Settings or the View menu.
- **A shorter sidebar.** Overview; Work (Projects, Agents); Running (Servers, Services); This Mac (Network, Storage, History, Processes). Stacks, Ports, Docker, Sites, Databases, Homebrew services and Process Tree now live inside these, and each thing is shown once.
- **Screens sum themselves up**: a strip of figures at the top and plain notes on what is worth knowing, such as memory well above a project's normal, a stopped database a project needs, a big upload or a disk that is filling up.
- **Projects and Agents show real numbers**: CPU and memory gauges, 24-hour history, ports, processes and what each coding agent started.
- **Liquid Glass throughout**: one backdrop behind the whole window, glass cards, and a glass selection that slides and can be dragged, in the sidebar, Settings and every switch.
- **About and Software Update are Devtop windows**, and the menu bar panel shows what is worth a look.

### Added
- **Widgets** for the desktop and Notification Centre, in small, medium, large and (Servers) extra large:
  - **Devtop**: CPU, memory, disk and network; on the larger sizes, servers, projects, working agents and alerts.
  - **Servers**: project, framework and logo, port, uptime, and whether your network can reach it; the larger sizes add CPU and memory, and databases and services.
  - **Projects**: memory, CPU, ports, branch, uncommitted files and unpushed commits.
  - **Agents**: coding agents working or idle, where, and what they started.
  - **Worth a Look**: a public port, a server left running, a runaway process.
  Widgets show what Devtop last saw, refresh every few minutes and more often while Devtop is open, and read a small summary Devtop keeps on your Mac. They use a solid background, so they stay readable when macOS dims the desktop or switches spaces.
- **Settings › Widgets**: a solid background (the default) or Devtop's colourful or neutral backdrop, and whether widgets follow Devtop's light or dark setting.
- **Appearance**: System, Light or Dark in Settings › General and in the View menu.
- `devtop://` links open a screen from outside the app, such as `devtop://servers` or `devtop://processes?q=port:3000`; the widgets use them.
- **Server cards name the framework, not the runtime.** Laravel, Next.js, Expo (with iOS or Android when it's a mobile build), Django, Rails, Phoenix, Spring Boot, ASP.NET Core and more, read from the command, the project's own files (package.json, composer.json, go.mod, Cargo.toml, pom.xml…) or a container's image, each with its logo. Databases and services get theirs too: Redis, PostgreSQL, MySQL, Caddy, Traefik, MinIO and others.
- Settings › General › Glass and background: sliders for how frosted the glass is and how strong the background colour is, with a live preview. Light and dark mode each keep their own background strength; dark starts fully subtle.

### Changed
- **Projects and Stacks are one tab, with real numbers for each project.** Running projects sit two or three across. Each card has CPU and memory gauges (its share of the Mac), its processes, ports, how long it has run and its disk reads and writes, its memory and CPU over the last 24 hours with peak and average, its heaviest processes, and plain notes worth knowing: memory well above the project's own 7-day normal, memory climbing over the last hour, a busy process, heavy disk writes, uncommitted or unpushed work, a server running for days, and anything Devtop already flags (a port conflict, a leak, a port open to the network). It also shows the framework and logo (read from the project's own files), git branch, ports and coding agents. Saved stacks that aren't running are below with Start, and suggested stacks are a compact list, six at first, each kept with Use Stack. Editor, terminal and Finder are on every card; editing a stack, stack logs, git clients, the repository, pull requests, Copy Report and Copy Path are under ⋯.
- **Agents shows what each agent is doing and has done.** A strip at the top gives the day at a glance: agents running and working, time worked today, sessions, processes started, ports opened and memory in use. Each running agent's card (two or three across) has CPU and memory gauges with everything it started, how many processes and which ports, how long it has been open and how long it worked, its activity over the session (green where it worked), the busiest things it started, and notes worth knowing: idle for a long while but still holding memory, servers it started, its project's uncommitted or unpushed work, a session open for days. The sessions timeline covers the last minute, 15 minutes, hour, 6 hours (the default), 24 hours or week, and zooms smoothly from one range to the next. Saved sessions show as soon as the screen opens, including ones still running from before Devtop started.
- **Servers: Ports, Services, Sites and Docker are one tab, and each thing appears once.** A strip at the top counts what is listening, your servers, containers, ports open to your network, public tunnels, problems and local domains. Port problems come next with Inspect and Stop. Your servers and your databases and services are cards, as on Overview. Containers are a compact list with their ports, local domains, usage, logs, restart, stop and start. Herd sites are a compact list. The port registry is one line (does it match what is running, and the next free ports, click to copy), with only what needs attention below it and the full board a switch away. Everything else (macOS, other apps, helpers) is one line per app with all its ports. The sidebar is shorter for it: Overview; Work (Projects, Agents); Running (Servers, Services); This Mac (Network, Storage, History, Processes). Old screen names open the screen they are part of now.
- **Services: Databases and Homebrew are one tab, for whatever you use to run them.** Database servers from DBngin, Homebrew (brew services) or started by hand are cards, each saying where it comes from and started and stopped through that tool; a running server is credited to the right one, so it is listed once. Homebrew's other services (nginx, dnsmasq, php…) are a compact list with start, stop, restart, logs and inspect. A strip at the top gives services running, databases, total size, open connections, projects using them and databases no project names. Worth knowing comes from each project's .env: a service that failed to start, projects whose database is stopped (once per port, with Start right on its card), a project pointing at a port where no server is set up, unusually many connections, and databases no project names. Each database card has its CPU, memory, connections, size and uptime, its largest databases and the project using each, TablePlus and logs, and under ⋯ Copy Connection URL and Copy Command-Line Client Command. Project settings are found where apps keep them, up to three folders into a project, in .env and .env.local. Servers shows each database or service once, as a chip with all its ports that opens Services.
- **Network shows who is using it, your work first.** A strip at the top gives download and upload now, how many apps are moving data, how much of it is your projects and agents, and the top download and upload. A chart shows the last three minutes. Worth knowing points out a big upload or download, or says it is quiet. Your projects and coding agents are listed first (each named properly and with its project or folder, instead of nettop's cut-off names), then apps and macOS (twelve at first, Show All for the rest). Every process with any traffic is listed, not only those past 1 MB, so your own dev servers show up. Click a row to see who it is connected to, right there in the list.
- Overview lists only the containers that don't already have a server card on it, so each shows once.
- **Storage scans by itself and puts what you can clean first.** The first visit each launch scans developer caches and project folders and looks for what is safe to clean, together, with one Scan Again for both. A strip at the top gives free disk space, caches, project folders, what is safe to clean and the largest item. Worth knowing warns when the disk is getting full, says how much can be freed safely, names the biggest cache with the tool's own command to clear it, and adds up node_modules across projects. Safe to clean comes first; caches and project folders sit side by side, ten each with Show All, and a folder already under Safe to clean isn't listed again.
- **History sums up the period you pick.** A strip at the top gives average and peak CPU and memory (with when each peak was), builds and tests run, and the busiest project. Worth knowing points out builds or tests that took much longer than usual, CPU pinned above 80% for a good part of the period, the project that used the most CPU time, and when memory peaked. The charts, builds table and projects table follow.
- **Processes and Process Tree are one tab.** A strip at the top gives how many processes, total CPU and memory (and which uses the most), how many belong to your projects and how many listen on a port. The table sits under a heading with its Filter menu and the List and Tree switch beside it; the sidebar keeps Processes selected in either view.
- **Projects opens with a strip of figures** like the other screens: projects running (and ready to start), total CPU and memory with the busiest project, ports listening, and uncommitted files and unpushed commits across them.
- **About and Software Update are Devtop windows** on the same backdrop with a glass card. About is the icon, name, version and three buttons (Website, GitHub, Licences). Updates show each step in one window (checking, up to date, an update with its notes and What's New, downloading, ready to install, installing, errors); Sparkle still checks the signed feed, verifies each update's signature and installs it.
- **Choices slide in Liquid Glass.** Settings' tabs, History's time range, Processes' List and Tree, and the Agents timeline use one glass control: the chosen segment sits on the same tinted glass as the sidebar, slides to a new choice, and can be dragged from one segment to another.
- **Settings sits on one backdrop**, title bar included, with white labels on the chosen tab. **Modules** are grouped like the sidebar (Work, Running, This Mac), one line each, with the full description on hover.
- The menu bar panel shows what is worth a look (the two most serious, and how many more), so problems such as a public port are seen without opening the window.
- The ⌘K palette lists screens in the sidebar's order, and its selection is the same tinted glass as the sidebar's.
- Why Is My Mac Slow fits what it finds, and the logs sheet is small when there are no logs to show.
- Settings › Data shows what Devtop keeps on this Mac (history, coding agent sessions, stacks, stack output), how much room each takes, and where it is. The welcome sheet and the module descriptions name the screens each feature is on.
- **One window, edge to edge.** The sidebar, toolbar and inspector show the same background as the content, so the window reads as a single surface in a window, in full screen, and in light and dark.
- **A tidier sidebar.** Overview sits on its own, then three groups: Work (Projects, Agents), Running (Servers, Services) and This Mac (Network, Storage, History, Processes). Each group folds away and remembers it. Overview, Projects, Agents and Servers (running containers) show live counts, and the CPU and memory graphs sit in a small glass card. ⌘1–⌘9 follow the new order.
- **The current sidebar item sits on Liquid Glass** tinted with your accent colour, instead of a solid fill. It glides to the item you pick, and you can press and drag it up or down to another item, as with tab bars on iPhone. ↑ and ↓ still move through the items.
- **Calm, consistent motion.** Changing screens is a brief crossfade instead of a hard cut. Screens that read data first (Docker, Databases, Homebrew) show the same small loading line, and only if the wait is long enough to notice, so quick loads never flash a spinner; their content then fades in the same way everywhere. Sidebar groups slide open and shut under their heading. Nothing bounces, and Reduce Motion turns off the sidebar highlight's spring.
- **One toolbar on every screen**: the screen's name on the left, lined up with its content; Commands, Diagnose and Pause in one glass group; and a full search field beside them that stays put when the inspector opens. The inspector is a full-height column whose button moves over it while it's open. The process filter moved from the toolbar to the Processes table it filters.
- **Liquid Glass everywhere.** Sheets are glass, Settings sits on the same backdrop as the window, and the title bar is no longer a black strip.
- Cards are glass without colour: no coloured outlines, and nothing from the desktop wallpaper tints them.
- **Buttons say what they do by colour**: Stop and Remove are red, Start is green, the main action of a sheet uses your accent colour, and everything else is plain glass. Dropdowns (History's project, the Filter menu, the watched server, a log's source) are glass capsules the same height as the controls beside them, opening a Liquid Glass menu. Export CSV matches the range control beside it.
- **Better use of space**: project cards put their two 24-hour charts side by side, and heaviest processes beside what is worth knowing; agents sit three across on a wide window; Network's traffic bars and Storage's size bars stretch across their rows; and the builds table's recent-runs chart uses the rest of the row.
- Settings tabs all have one size, so nothing is cut off. Sheets that only show information close with Close.
- **Each screen's name lines up with its content** in the toolbar, and every screen starts the same distance below it (Processes sat higher).
- **Cards stand out in light mode**: a whiter pane with a fine edge and a soft shadow, where before they almost disappeared into the background.
- **Charts move smoothly.** Sparklines scroll as new readings arrive instead of redrawing, gauges sweep to their new value as their figure rolls over, per-core CPU bars and every usage bar ease to their new size, and summary figures roll from one number to the next. History crossfades between ranges. All of it is off under Reduce Motion.
- **The inspector's icon is larger**, so the process or server it describes is easier to recognise.
- **Demo mode is fuller and more believable**: a web shop with its API, a blog, a mobile app, a machine-learning API with a worker, containers, databases, local models, coding agents with a week of history, and stacks that aren't running, without every feature showing at once.

### Fixed
- The sidebar's glass could vanish from the selected item (most often Projects or Agents) after a group was folded or unfolded.
- A lighter rectangle no longer covers the top-left quarter of every screen on macOS 26 and later.
- Opening Processes with a process selected no longer scrolls the first rows under the column headers.
- The screen name no longer goes missing after choosing Light when the Mac is in dark mode.
- The menu bar panel and the ⌃⌥Space command panel open over another app's full-screen window, and on the screen you are using, instead of not appearing or jumping to Devtop's own window. The command panel no longer switches apps: you can type into it right away, and Esc or a click elsewhere closes it.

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
