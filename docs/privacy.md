# Privacy

Devtop runs entirely on your Mac. It has no accounts, analytics or telemetry. It goes online for things you start, to check CI/CD (which Settings can turn off) and known security problems in your projects' packages, and once a day for updates: every case is listed under [Network access](#network-access).

## What it reads

| What | Why |
|---|---|
| Process list, CPU, memory, disk, threads (kernel APIs) | The core of the app. |
| Command line and working folder of **your own** processes | Friendly names and which project a process belongs to. |
| Listening sockets and open files of a process you select | Ports, the inspector, and finding log files. |
| `.git` folders of your projects: running ones, saved ones and, while Git is open, those in your projects folder | Branch, changed files, commits and branches (Git module), read with git on this Mac. |
| `PORTS.md`, if you keep one | Port ownership, imported into Devtop's own list. |
| A saved project's own files: manifests (`package.json`, `composer.json`, `pyproject.toml`, `go.mod`…), Procfiles, compose files, workflow files and the code that declares its jobs, routes and mail settings | Working out its parts, ports, jobs, tests, mail and where it goes live. |
| Keys in a project's `.env` that say how it runs: database, queue, cache, session, mail and `*_URL` settings (`DATABASE_URL` and mail URLs with the password removed) | Its database, jobs, mail and addresses. Password values are skipped, except when you ask Devtop to fill, copy or share `.env` (Fill from Example, `devtop env share`, Fix with Agent's undo copy). |
| Docker socket, DBngin's helper, Herd's config files | Their modules. |

It **never** reads other processes' environment variables, keychains or browser data.

## What it stores

All under `~/Library/Application Support/Devtop` and `~/Library/Logs/Devtop`, readable only by you:

- `history.sqlite`: one row a minute for each project (CPU and memory), build durations and response times. Kept 30 days (builds 180 days). Clear it in Settings › Data.
- `agents.json`: coding-agent session timelines (process names and ports, never conversations). Kept 7 days.
- `agents-used.json`: for each project, which coding agents worked on it and when each last did. For work from before Devtop was installed, the project page also looks at the dates of the files in `~/.claude/projects`, never at what they say.
- `stacks.json`, `running.json`: your saved stacks and what Devtop started.
- Logs of stack parts you start.
- `Domains/`: your local domains (`routes.json`), their settings, and Devtop's certificate authority and certificates (`Certificates/`, private keys readable only by you). devtopd's log is `~/Library/Logs/Devtop/devtopd.log`. Requests through your domains are kept in memory only (the last 1,000), for Domains › Activity.
- `widget.json` and `widget-icons/`: the small summary the desktop widgets show (CPU, memory, disk and network figures; your projects, running servers, coding agents and alerts by name, address and port; the sender and subject of the newest caught mail; the latest builds, the branches with uncommitted work and the open public links; framework logos). Rewritten every few seconds while Devtop runs. The widgets can read only these two, nothing else in the folder, and have no network access.

### What local domains change outside that folder

Only when you set them up, and all removed by Domains › Setup › Remove Local Domains:
- `~/Library/LaunchAgents/io.github.islandboymv.devtop.domains.plist` (devtopd, as you);
- the network helper: `/Library/LaunchDaemons/io.github.islandboymv.devtop.helper.plist`, its program in `/Library/PrivilegedHelperTools`, its state in `/Library/Application Support/Devtop` and its log in `/Library/Logs/Devtop`;
- one file in `/etc/resolver` per domain (each starts with `# Added by Devtop`), a loopback alias (127.77.0.1) and pf rules in their own anchor;
- Devtop's certificate authority in your login keychain, trusted for your user.

### Connecting coding agents

Only when you click **Connect** on Agents, Devtop adds a `devtop` entry to that app's own list of MCP servers: `~/.claude.json` (through `claude mcp add`), `~/.codex/config.toml`, `~/.cursor/mcp.json`, `~/.gemini/settings.json`, `~/.codeium/windsurf/mcp_config.json` or VS Code's `mcp.json`. Everything else in the file stays as it was, and the file as it was before Devtop first changed it is kept beside it as `<file>.before-devtop`. **Disconnect** takes the entry out again. The connected app runs `devtop mcp` on this Mac; what it reads through it goes to that app, and from there to whichever service the app uses, not to Devtop.

### Git

Reading never contacts a remote. Devtop fetches, pulls or pushes only when you press that button, to the remotes the repository already has, with the sign-in git already has on this Mac; it never asks for or stores a password. Commits carry the name and email from your git settings, and run the project's own hooks. Copies saved before discarding stay in the repository under `refs/devtop/` and are never pushed.

### CI/CD

Devtop runs `gh` with the account it is signed in to, and never sees its token. It reads runs, jobs, logs, commit checks and the branch's pull request, and keeps them in memory only. Running something again or cancelling it happens on GitHub for everyone, so Devtop asks first. A log goes to a coding agent only when you press Fix with Agent and start it.

### Fix with Agent

Only when you click **Start Fix**, Devtop runs the agent you chose (Claude Code, Codex, Gemini CLI or OpenCode) in the project folder with the problem and its log. What the agent reads goes to the service it uses, as when you run it yourself. Before and after, Devtop saves the project's files as hidden git objects under `refs/devtop/fixes/` (never pushed, your branch and staging untouched) and keeps copies of its `.env` files in `fixes.json` in Devtop's folder, readable only by you, so Undo can put them back. Diffs on screen mask `.env` values. Forget removes a fix's record.

### Scheduled tasks, dumps, Xdebug and SSH

Scheduled tasks run the commands you set, only while Devtop is open; their output goes to Devtop's log folder. Catching dumps runs a small PHP listener on 127.0.0.1:8139 while Devtop is open; dumps are kept in memory only, never written to disk. For PHP that Devtop starts, it adds environment variables (and a folder of one-line ini files in Devtop's folder) to send dumps there or load Xdebug; your project, php.ini and Herd's settings are not changed. Installing Xdebug for Homebrew's PHP runs Homebrew's `pecl`, which downloads Xdebug from pecl.php.net, only when you confirm it.

SSH reads `~/.ssh/config` and the files it includes, the server names in `known_hosts` and the `.pub` files in `~/.ssh`. To see whether a server answers, it opens a connection to its SSH port and closes it. It never opens a private key itself: signing in, tunnels and checking a key for a passphrase are done by macOS's own `ssh` and `ssh-keygen`. When you open a server, press Check or try a key, Devtop signs in with your own ssh setup and asks how the machine is doing (uptime, memory, disks, updates, failed services, containers, listening ports, certificate dates). It changes nothing there, never confirms a new server for you, and keeps the answer in memory only. Saving a server adds its lines to `~/.ssh/config`, after copying the file to `config.before-devtop`.

### Database servers

Servers you make on Services keep their data in `Databases` in Devtop's folder, with a LaunchAgent that runs them as you (in `~/Library/LaunchAgents` only while one is set to start at login). They listen on 127.0.0.1 only. Making one may run `brew install`, which downloads from Homebrew. Deleting one moves its folder, data included, to the Trash.

### Settings backups

A backup file holds your stacks (with their commands and any environment variables you gave a part), local domains, scheduled tasks and preferences. It doesn't hold logs, history, mail, dumps, fixes, certificates or keys. Keep it as you would your project settings. Before a restore, a copy of your current settings goes to `Backups` in Devtop's folder.

## Network access

devtopd listens only on 127.0.0.1 (and Devtop's own loopback address): your domains are not reachable from your network. It passes on DNS questions for names it doesn't own to the DNS servers macOS already uses, and connects to the targets you set for your domains.

Devtop makes network requests only:
- to a **local** server (127.0.0.1) when you click Check, choose to watch its response time, or while a saved project is running (its health check: a connection to the port every 15 seconds, and a page when it starts, when you open the project, and every 10 minutes, or every minute for a health path you set; more often for a short while when something looks wrong),
- to the local Docker socket,
- while a tunnel (ngrok or cloudflared) is running, to that tunnel's own API on `127.0.0.1`, to read its public address. Nothing leaves your Mac,
- to a repository's own remotes, when you press Fetch, Pull, Push or Publish,
- to GitHub, through its `gh` command, while a project's Overview or CI/CD page is open, when you press Check CI/CD, after a push made in Devtop until its runs have finished (at most an hour), and every 15 minutes in the background for your saved projects' repositories, so a failed build shows in the menu panel and widgets. Settings › General › "Check CI/CD for my projects" turns off both the Overview and the background checks; turning off the Git module stops all of it,
- to your package registries, when a project's Overview or Health tab is open, at most every 6 hours per project: its package manager's own audit and outdated commands (`npm`, `pnpm`, `composer`), which send the project's dependency list to that registry, as they do when you run them yourself,
- for reverse DNS on the Network screen, to show host names,
- while SSH is open, to each server in your SSH config on its SSH port, to see whether it answers (no login); when you open a server, press Check or try a key, it signs in with ssh,
- when you click **Share** on a part: Devtop runs Cloudflare's `cloudflared` quick tunnel, which connects to Cloudflare and gives that one server a temporary public address until you stop it or quit Devtop. Anyone with the address can reach the server meanwhile. Nothing is shared until you click,
- for a **permanent** public link, which you set up with your own Cloudflare account: `cloudflared` and Cloudflare's API, with the domain-scoped token `cloudflared login` saved in `~/.cloudflared/cert.pem`, to create and later remove the link's DNS record. Nothing is sent anywhere but Cloudflare,
- when you choose **ngrok** for a link: the `ngrok` program you installed, with its own sign-in,
- when you ask for it: `brew install` (Homebrew), installing Xdebug (pecl.php.net), and agents you start with Fix with Agent (the service that agent uses),
- once a day, to fetch the update feed (`appcast.xml`) from the project website. Sparkle sends no personal data or system profile; you can turn checks off in Settings › General.
