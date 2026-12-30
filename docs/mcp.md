# Devtop for coding agents (MCP)

Devtop has a [Model Context Protocol](https://modelcontextprotocol.io) server built in. A connected agent works with the projects you saved in Devtop: the same ports, addresses, logs, email, databases and tests you see in the app.

A coding agent can read your code, but not what happens when it runs. With Devtop it can start the project, hear about a crash as it happens, read the email the app sent, and check its work before it says it's done.

## Connect

In Devtop, open **Agents** and click **Connect** beside your app: Claude Code, Claude Desktop, Codex, Cursor, Gemini CLI, Windsurf or VS Code. Devtop adds one entry to that app's own list of MCP servers and keeps a copy of the file from before. **Disconnect** takes it out again.

For any other MCP client, use this entry:

```json
{
  "mcpServers": {
    "devtop": {
      "command": "/Applications/Devtop.app/Contents/Helpers/devtop",
      "args": ["mcp"]
    }
  }
}
```

The server speaks MCP over stdio. When Devtop is updated, connected agents move to the new version by themselves.

### As a Claude Code plugin

Instead of **Connect**, you can add Devtop to Claude Code as a plugin. It brings the MCP server and the devtop skill (below) in one step, and the Devtop app still has to be installed:

```text
/plugin install devtop --marketplace islandboymv/devtop
```

Use one or the other: with both, Claude Code sees Devtop's tools twice.

## The devtop skill

Tools alone don't make an agent reach for them: asked to "run the app", it will often type `npm run dev` in its own shell. So Claude Code and Codex also get a **devtop skill** when you connect them, in `~/.claude/skills/devtop` and `~/.codex/skills/devtop`. It tells the agent to:

- run servers through Devtop instead of a shell;
- take new ports from `free_port`, and save them in the same change;
- never move a locked port, or stop a process it didn't start without asking;
- open projects at their local domain;
- check the work after starting it (`wait_for_problem`, `smoke_project`).

It also says where each framework reads its port, and what to do when a port is taken, a sign-in redirect stops matching, or mail doesn't arrive.

Devtop keeps the skill up to date as Devtop updates, and **Disconnect** takes it out. If you already have a skill called `devtop` of your own, Devtop leaves it alone.

For any other agent, `devtop skill` prints it (paste it into the agent's rules), and `devtop skill install` puts it in the Claude Code and Codex folders. On the Agents screen, **⋯ › Copy the devtop Skill** beside "Another app" copies it.

## Things to ask

- *Start the shop and check that sign-up works.*
- *The coupon test is failing. Can you fix it?*
- *Why does the API keep crashing?*
- *Put the new docs site on a port nothing else uses, with its own address.*
- *Did the last push pass, and if not, why?*

## What it can and can't do

- `query_database` refuses anything that writes, and opens the session as read-only.
- `stop_port` stops only servers that belong to your project folders, and never Docker.
- `.env` checks give the names of settings, never their values. Database passwords are never shown.
- Reserved ports you locked can't be released by an agent.
- `save_checkpoint` keeps your uncommitted work before a risky change.
- Every tool says whether it only reads. **Your agent's own settings decide what it asks you first**, so check them before you let it work alone.
- The server runs on your Mac. What an agent reads through it goes to the service that agent uses. See [privacy](privacy.md#connecting-coding-agents).

## Changing a project

Use `update_project` with `project` (a name such as `"shop"`) or `folder` (a path inside it).
Name the `part` to edit. A new part also needs a `command`. For example,
`{"project":"shop","part":"web","port":3001}` changes the port Devtop watches.
Restart a running part to pick up changes.

| Field | What it does | Example value |
| --- | --- | --- |
| `command` | Sets the command that starts the part. | `"npm run dev"` |
| `port` | Sets the port to watch. Use `0` for none. | `3001` |
| `part_folder` | Runs the command in this subfolder. Use `""` for the project root. | `"apps/web"` |
| `health` | Checks this path for readiness. Use `""` to clear it. | `"/up"` |
| `extra_ports` | Replaces the list of other ports this part uses. | `[3002, 3003]` |
| `after` | Names the parts that must be ready first, here or in another project. | `["api", "identity:auth"]` |
| `wait_for_port` | Waits for these ports to accept connections before starting. | `[5432]` |
| `env` | Sets variables for this part only. Use `null` to remove a key. | `{"LOG_LEVEL":"debug","TRACE":null}` |
| `trust_devtop_ca` | Lets this part trust Devtop's local HTTPS certificate authority. | `true` |
| `restart_on_change` | Restarts the part when its code changes while the Devtop window is open. | `true` |
| `watch_ignore` | Replaces the extra folders ignored on code changes, relative to the part's folder. | `["tests/output", "reports"]` |
| `remove` | Removes the named part from the project. | `true` |
| `stop` | With `remove`, stops a running part first. | `true` |
| `auto_start` | Starts the whole project at login. | `true` |
| `auto_restart` | Restarts a part if it crashes. Applies to the whole project. | `false` |

Use `[]` to clear `extra_ports`, `after`, `wait_for_port` or `watch_ignore`. To edit several parts together,
pass `parts` instead of `part`, for example `{"project":"shop","parts":[{"part":"web","port":3001},{"part":"api","port":8080}]}`.
Devtop applies these changes in order and saves them only if all succeed.

## All 45 tools

### Run projects

| Tool | What it does | Changes something |
|---|---|---|
| `list_projects` | Saved projects and their parts: command, port, whether each is running, its local address, parts the code needs that aren't set up, and the app a booted simulator runs from it |  |
| `start_project` | Start a project, or one part, the way it was set up | Yes |
| `stop_project` | Stop a project, or one part | Yes |
| `restart_project` | Stop and start again, for example after changing `.env` | Yes |
| `add_project` | Save a project folder; Devtop works out its parts and ports | Yes |
| `update_project` | Change, add or remove parts of a project | Yes |
| `remove_project` | Take a project off the list; its files stay | Yes |
| `review_projects` | Compare projects with their code: missing schedulers, queue workers and the like |  |
| `add_missing_parts` | Add the parts `review_projects` found, or mark them as not needed | Yes |

### Find out what went wrong

| Tool | What it does | Changes something |
|---|---|---|
| `read_logs` | The latest output of a project's parts |  |
| `find_problems` | What is wrong now: port clashes, stuck or growing processes, parts that failed to start |  |
| `wait_for_problem` | Wait until a part crashes or logs a new error, then say what and why |  |
| `read_dumps` | The latest PHP `dump()` output, with where it was called |  |
| `recent_requests` | The latest requests through local addresses: path, status and time |  |
| `project_health` | Whether a project can run: settings, packages, versions, databases, migrations |  |

### Ports

| Tool | What it does | Changes something |
|---|---|---|
| `list_ports` | Every listening port, its process and its project |  |
| `port_owner` | What is on one port, and which project it belongs to |  |
| `free_port` | A port that is free and not given to another project |  |
| `stop_port` | Stop the server on a port, if it belongs to one of your projects | Yes |
| `port_registry` | Every port given out, running or not |  |
| `reserve_port` | Keep a port for something outside a project, such as a container | Yes |
| `release_port` | Give a reserved port back; locked ones are refused | Yes |

### Local addresses

| Tool | What it does | Changes something |
|---|---|---|
| `list_domains` | Local addresses, where each leads and whether it answers |  |
| `add_domain` | Give a port an address such as `https://shop.test` | Yes |
| `remove_domain` | Remove a local address | Yes |
| `test_domain` | Check an address end to end: name, certificate, app and proxy |  |
| `switch_to_domain` | Move a project's settings from `localhost` to its address | Yes |

### Email

| Tool | What it does | Changes something |
|---|---|---|
| `read_mail` | Email your projects sent, with links and codes |  |
| `check_mail` | What Gmail, Outlook, Apple Mail and others would get wrong in an email |  |
| `wait_for_mail` | Wait for an email, such as a sign-up message, and return it |  |
| `connect_mail` | Send a project's email to Devtop instead of real inboxes | Yes |

### Tests and checks

| Tool | What it does | Changes something |
|---|---|---|
| `run_tests` | Run a project's tests (each app's, plus Playwright, Cypress and e2e suites anywhere in it); each failure comes with its file, line and message. A suite that starts its own servers on the project's ports runs only when asked for by name |  |
| `last_test_results` | The last results, without running anything |  |
| `set_smoke` | Save addresses a project should answer, and how | Yes |
| `smoke_project` | Ask each of those addresses once |  |

### Settings, data and jobs

| Tool | What it does | Changes something |
|---|---|---|
| `check_env` | What `.env` lacks compared with its example; names only, never values |  |
| `fill_env_from_example` | Create `.env`, or add what it lacks; nothing existing is changed | Yes |
| `list_databases` | The databases a project uses, and whether they are running; never passwords |  |
| `query_database` | Run one read-only query on PostgreSQL or MySQL |  |
| `list_jobs` | Background work: Laravel queue workers, schedules and failed jobs; Python workers (Celery, RQ, Dramatiq, arq, Huey) and timed jobs (APScheduler, Celery beat, schedule), with the settings they read that .env doesn't set |  |
| `retry_failed_jobs` | Send failed Laravel jobs back to the queue | Yes |

### Git and CI/CD

| Tool | What it does | Changes something |
|---|---|---|
| `git_status` | Branch, changed files, and what is to push or pull |  |
| `save_checkpoint` | Save uncommitted work without touching the branch or staged files | Yes |
| `ci_status` | GitHub Actions: what is running, and how the last runs ended; then where the project goes live (a server over SSH, Vercel, Railway, Fly, Firebase, Expo EAS, GitHub Pages…) and the addresses it serves |  |
| `read_ci_log` | The lines around what went wrong in a run |  |

## Fix with Agent

It works the other way too. When a part crashes, **Fix with Agent** gives Claude Code, Codex, Gemini CLI or OpenCode the log and the project, shows its steps, then lists every file it changed. Keep the changes, or undo them in one click.
