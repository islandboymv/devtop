# Changelog

All notable changes are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [Unreleased]

### Added
- **A new menu bar panel.** It is a glance now: your Mac's figures on one line, what needs you with the button that deals with it, the projects you are on with Open, Start and Stop, and one row for mail, Git, agents and public links. Type a few letters and press Return to start or open any other project. It is solid, and light or dark as Devtop is.
- **Redrawn desktop widgets, and four new ones.** Mail, Builds, Uncommitted Work and Public Links join Devtop, Projects, Servers, Agents and Worth a Look. The Projects widget lists your saved projects with their .test addresses, and the medium and large ones start, stop and open them. Every widget has proper light and dark colours, logos included.
- **Several public links for one server.** A server can have any number of temporary and permanent links at once: one with a password for a client, another for webhooks. Each has its own Stop, the Stack card on a project's page lists them all, and a tunnel you started yourself is listed beside them.
- **Arrange your projects your way.** Make your own categories on Projects (a client, a team, experiments) and tick the projects that belong in each from one searchable list, fold the ones you don't need, and drag cards into any order or from one category to another. Hide the projects you rarely open: their category says how many are hidden and shows them with one click, and search still finds them. The menu bar follows your order, and Sort Automatically goes back to pinned, running, then by name.
- **Devtop can keep your whole port list.** Besides your projects' ports, reserve ones for databases, containers and test servers, and lock those that must never move, such as a sign-in redirect's. Coming from a PORTS.md, Keep in Devtop brings everything over in one step, so there is one list instead of two. A settings backup includes it. Agents read and add to the same list, and `devtop registry` prints it.
- **Update cloudflared and ngrok where you share.** When a newer one is out, the share window says so with an Update button; links that are on stay up. A copy that didn't come from Homebrew can be updated too, in Settings › Sharing.
- **A friendlier first start.** Setup is six short steps with a progress bar: what Devtop does, your projects, the features to switch on (ticked from what Devtop found), local addresses with HTTPS and the mail catcher (off until you turn them on, with the two password prompts explained first), coding agents to connect (only with their Connect buttons), and what to try first. Return continues, Escape skips, and skipping keeps only what you confirmed on the steps you passed.
- **Getting started on Overview.** After setup, a small card lists five first things to do (add a project, start it, give it a .test address, catch an email, connect a coding agent), each ticked off from what Devtop sees. It hides itself when all are done or when you close it.
- **What's New plays each highlight.** A short scene shows every feature at work, one after another, with a burst of colour when it opens; click a highlight or use the arrow keys to play it. It plays through once and then rests, and stands still with Reduce Motion on.
- **What's New after an update.** A sheet with the highlights of every version since the one you last ran, newest first, each with a button to the screen that shows it, a link to the full release notes and a quieter star link. It replaces the one-line note on Overview, and Help › What's New in Devtop opens it any time. A first install never sees it. A test fails when the version being built has no What's New entry.
- **Check a caught email's HTML.** A Check tab beside HTML, Text, Headers and Source says how much of the email's HTML and CSS real mail apps support, and lists what they don't, most widely broken first: which apps, which lines, and a link to the details. Leave out Windows, macOS, iOS, Android or webmail. The warnings about links to this Mac, missing alt text and no plain-text version are listed there too. The results come from caniemail.com's tests, built in, so the email never leaves your Mac. Coding agents have it as `check_mail`.
- **Slow memory growth is noticed.** When a project's dev server has grown to three times the size it settled at and past 4 GB (less on a Mac with little memory), however slowly, "Worth a look" and a notification say so, with a Restart button.
- **A clearer Tests tab.** While tests run you see how many passed and failed so far, the time, and a bar against the last run, with the files that just finished and any failure on top. Afterwards every test file is listed with its counts and time, failed ones first, then the slowest; click one for its tests. The runner's own output is behind Show Output, with its colours. Works with Laravel, Pest, PHPUnit, Vitest, Jest, pytest, Go, Cargo and Swift.
- **Hide the Dock icon.** Turn off Settings › General › Show in Dock and Devtop lives in the menu bar: open its window from there or with ⌃⌥Space, and closing it leaves Devtop running. The menu bar icon can't be hidden at the same time, so there is always a way back. ([#11](https://github.com/islandboymv/devtop/discussions/11))
- A project's "At a glance" says which coding agent worked on it last and when, instead of "None", and names the agent that is working now.
- **Git for every project.** A project's new Git tab lists what changed, shows each file's lines, and commits the files you tick. Fetch, Pull and Push carry their counts; a pull that would need a merge stops and says so, a merge that would conflict isn't started, and nothing is ever force-pushed. Make, switch and delete branches, and bring your changes along or leave them set aside on the branch. After a pull or a switch, Devtop lists what the project needs: changed packages, new migrations, new .env settings, submodules, a restart.
- **Projects with several repositories.** A folder with api/ and web/ each a repository, submodules, and clones inside a repository each get their own changes, branch and push. After Fetch All, Pull or Push, each repository's row says what happened to it, and an app left out of git beside the others is pointed out. A monorepo is marked as one and lists its apps, each with its own changes and commits to push and pull; pick an app to see and commit only its files. Opening just one app's folder shows and commits only that app's files.
- **CI/CD beside your code.** A project's Git tab shows how the branch you're on stands on GitHub Actions, and what services such as Vercel said about it. Open a run for its jobs and steps; a failed one shows the lines of its log around the error, can be run again, or handed to a coding agent. Push from Devtop and a notification says how its runs ended. Check CI/CD on the Git screen asks for every repository at once. Uses GitHub's own `gh` command and its sign-in.
- **A project's Overview shows its CI/CD**: what is running now, with the step it is on and how long it usually takes, and how each workflow's latest run ended, with the step that failed. Click one to open it.
- **A Git screen** lists every repository with work not committed, pushed or pulled, with Fetch All and Pull for the ones that only need to move up.
- Files that look private (.env, keys) or very large aren't ticked unless you tick them. Discarding saves a copy first and moves new files to the Trash.
- **The setup guide and What's New explain connecting agents with MCP**: what it is, what Devtop's tools do, and the three steps from Connect to a first question you can copy. How It Works on Agents opens the same page. They no longer say agents always ask first: that is up to each agent's own settings.
- **The setup guide shows what you choose.** Beside every step a picture plays what it is about; ticked projects and features appear in it as you tick them, and the address and agent scenes use your own project's name. Setup and What's New are larger windows.
- Help › Setup Guide opens the setup steps again. It starts from your current choices, ticks nothing for you, and changes only the steps you continue past.
- **Saved projects are compared with their code.** When a Laravel app has come to need a scheduler, a queue worker or Reverb since you saved it, its Health tab says so and names what the scheduler would run, with Add Part and Not Needed. Nothing is added on its own.
- **More for coding agents.** They can compare your projects with their code and add a missing part (review_projects, add_missing_parts), see what isn't committed or pushed (git_status), follow GitHub Actions after a push (ci_status) and read why a run failed (read_ci_log).
- **Connected agents keep up by themselves.** After Devtop is updated, each agent's connection moves to the new version within seconds and tells the agent about new tools, without waiting for it to ask and without reconnecting.
- **The log of a run while it runs.** On a project's Overview and its CI/CD page, a running workflow shows each step's output as soon as the step ends, with a clock on the one running now. GitHub doesn't share a step's output before it ends, so that one has a link to GitHub's page. Failed and passed runs have Show Log there too. Agents read the same with read_ci_log.
- **New Project goes step by step and makes whole projects.** Say what you're making (one app, a website with its API, an admin beside them, a phone app), see it as a picture, pick each app's starter and name it; the rest is filled in, and its folder and addresses follow the name as you type. A database can be made on a server that is stopped: Devtop starts it first. Several apps share one folder and one git repository, each with its own port and https address, start in the right order, and know where the API is. Expo joins the starters, and Express and FastAPI ones let the project's own website call them.
- **⌘K does the likely thing.** Type a few letters of a project (or its initials) and press Return: a stopped one starts and opens in the browser when it answers, a running one opens. ⌘Return is its page, ⌘E your editor, ⌘L its logs, and Tab lists everything else: restart, stop, tests, git, health. With nothing typed it starts with what needs you, such as a crashed part or new errors. What you choose often comes first. ⌃⌥Space does the same from any app.
- **You see a project start.** A card in the corner fills at the pace the project usually takes, says when its page really answers, with Open, or says why it didn't start.
- **Your projects on Overview**, right under the Mac's own figures, each one click from started, opened, stopped, or restarted after a crash. Cards on Projects have the restart button too.
- **Commit, pull and push from the Git screen.** Each repository has its next step on its row: Commit… opens a small box with the files and a message, Pull and Push do it at once. Push at the top does every repository that only has commits to add.
- **New Project installs what is missing.** When Rails, PHP, Node.js, Python or Go isn't on your Mac, the button says Install Rails and Create, and Devtop does both. If a step fails, Try Again goes on from there.
- **SSH shows how your servers are doing.** Open one for its memory, disks, load, updates, certificates, failed services and containers with their logs, what needs attention first. It only reads, and only when you open a server or press Check All.
- **When a server can't be reached, SSH says why**: it is off, SSH isn't running, its name doesn't exist, your key isn't accepted, or its identity changed, with what to do about it.
- **SSH finds the servers you have used before** and saves one under a name in two clicks. Keys show their type, age and which servers use them, and can be tried on a server or put on one.
- **One-click tunnels.** An opened server offers the databases it runs. A tunnel can belong to a project or stay open on its own.
- **A project's server on its Overview.** Link the server it is deployed to, offered when a workflow deploys over SSH, and connect in its folder, read its logs or reach its database from there.

### Fixed
- **Servers that share a project are told apart.** The Request flow gives each one its own box, so a script running in the folder no longer looks like another address of your app, and its green lines follow real requests. Servers names the part, or what was started, beside each row, and a Python script in a Swift project says Python.
- **Widgets keep up with updates.** The widgets' process ends when Devtop is replaced or quits, so after an update the gallery lists every widget and draws them as they now are, not as the old version did. Their previews use the look you chose, solid unless you picked another.
- **Logos survive a change of appearance.** Next.js and other black logos vanished on white cards when Devtop was set to light on a dark Mac.
- **Public visits show the public address.** Domains › Activity names the address a visitor typed, not the local domain behind it.
- Devtop could use a whole processor core for as long as it ran after a permanent public link was added, changed or turned off.
- A public link on your Cloudflare domain could show a new page with yesterday's stylesheet, because Cloudflare keeps such files for hours. Visitors now always get the current ones, unless your app sets its own caching.
- Desktop widgets could show servers, agents and alerts from hours ago while Devtop's window was hidden.
- A temporary link Cloudflare never publishes no longer says Resolving for minutes and then fails without a reason. Devtop says when it is waiting for Cloudflare, gives up after three minutes, explains why, and offers Try Again. A permanent link whose name isn't published says so too, instead of resolving forever.
- Adding or switching permanent links in quick succession could leave an older connector running that didn't know the newest names, so those links sometimes answered 404.
- A short CI/CD log no longer leaves an empty space above its first line.
- **A new icon.** A mug with a port on it, `{ : }`, and a green light for what's running. On macOS 26 and later it has a light and a dark version. The menu bar shows `{ : }`.
- A search server or database that starts with a project no longer gives the project its name and logo.
- **Projects say what they're really built with.** A Svelte, Vue or React site is named as that instead of Vite, Cloudflare Workers and WordPress plugins are recognised, and Payload, Filament and the library in front of an API are shown beside the main framework. The part you open comes first.
- **The things to set up are the real ones.** A card's count now covers every app in the project, the same as its Health page. No more warnings about packages when there are none to install, about each package of a workspace, about Node or Go versions that are fine, or about Redis when a Laravel app doesn't use it.
- The Agents page was empty for an agent whose command-line program comes inside an app bundle in a hidden folder.
- A project with only a terminal or a coding agent open in it no longer counts as running, and an open terminal no longer adds hours to it in Time per project.
- A project Devtop itself started is no longer reported as having "no terminal" after Devtop restarts.
- A project's card shows the web app's address or port rather than its API's, and a domain row names the part it goes to.
- A project added by the setup guide or Add Project keeps the port its own files name (`next dev -p 4003`, `SERVER_PORT=8010`) instead of getting a new one, and in a monorepo each part gets the port listed for it.
- Settings › Sharing said cloudflared and ngrok were up to date when Homebrew had just heard of a newer version.
- A permanent Cloudflare link can be made again when cloudflared is a version behind. Its notice about the newer version was read as part of its answer, so Devtop tried to make a tunnel it already had.
- Devtop could quit when a page gained a section while it was still being put together. Pages opened while the window is covered are complete when you come back to it.
- Clicking a figure to filter a page (Processes, Servers, Git) marks it with a box of its own that slides from one to the next, instead of one that ran into the figure beside it. On Servers the figures keep counting everything while a filter is on, and a search without matches keeps them and offers Show All.
- The toolbar's search and buttons are one height and end in line with the cards below; the title starts in line with them.
- The port registry no longer says a project is missing when it is kept a folder deeper in your projects folder.
- Choosing another source in the log viewer can't leave lines of the previous one in the list.
- Starting a project whose port another program holds says so at once, naming the program, instead of showing Starting for two minutes.
- Memory no longer grows slowly as you move between screens.
- Git commands left their files open for half a minute after finishing, so a Mac with many repositories could have thousands open at once. They close at once now.
- A project's tabs no longer say "Processes 0" and leave out its ports for a moment after you come from a screen that doesn't list servers.
- Settings › Sharing no longer asks for an ngrok authtoken when you are signed in.

- A command of several words in `.devtop.yaml` (`command: npm run dev`) was run as one word, so a project added from the file New Project writes didn't start on a teammate's Mac.
- **One "open to the network" note per project.** A project with several open servers filled Worth a look with the same line. It is now one line that names the ports, with each server in its tooltip. It opens the project instead of offering to stop it, and stays dismissed until other ports are open.- Stopped projects, their domains and suggested stacks show the framework or language of each part (Laravel, Next.js), read from its folder, instead of a plain icon until they ran. An app in a folder of its own is named by that folder, so a FastAPI server no longer says Python.
- A stopped project could say Running, beside a Start button, because Devtop's own git check had been caught in its folder; and a card kept saying so after its project stopped. A saved project now runs only when one of its parts or servers does, and the status, the button and the counts always agree.
- A saved project with no git repository or package file showed "ready to start" while it ran. It now shows its memory and CPU like the others.
- Sheets and windows showed macOS's grey for a moment before taking Devtop's colours. They now open in them.
- In lists with boxes to tick (setup, groups, secrets, moving a port), clicking anywhere on a row ticks it, not just the box.
- A server that answers with several processes (`php artisan serve` with workers, a Node cluster) was listed once per process. It is now one server, with the memory and CPU of all of them, and Stop ends them together.
- Opening a process from a server, project or agent left its filter (pid:812) in the search field on every screen afterwards. It now goes when you move to another screen, or click Processes again; a search you typed yourself stays.
- The Jobs tab showed nothing of a Laravel app that sits in a folder beside its front end: no queue worker, scheduler, failed jobs or scheduled commands. It now has them for every Laravel app in the project, and the morning summary, the mail setup and Add Service find such apps too. An app whose jobs run as they're sent (QUEUE_CONNECTION=sync) is no longer told it lacks a worker.
- Browse in a database server's menu (Services) was a submenu of every database, which was easy to lose before picking one. It now opens the browser straight away, and the database is chosen there.
- The domains of a project you stopped were marked "Not running" in orange, as if something was wrong, and requests from tabs left open counted as failed. They now say "Stopped" in grey, and only a crash or a part that runs without answering stands out.
- Sheets (What's New, New Database Server, New Database, logs and every other one) drew macOS's grey sheet material, which clashed with the app's colours and the cards inside them. They now use the same backdrop as the main window.
- Images in caught mail showed as empty boxes: the viewer only allowed images embedded in the message, and didn't resolve those either. Images from the web and from a project's own dev server (http://localhost, http://bakery.test) now load, images sent inside the message (cid:) show in place and are no longer listed as attachments, and scripts still never run.
- Clicking a link in a caught email opened the page inside the mail pane, where it stopped half loaded (scripts are off there). Links now open in your browser, and the email stays put.
- The Phone preview of a caught email cut off anything wider than the screen. It now shrinks a wide email to fit, as phone mail apps do, inside a phone-sized frame.
- A project's Pages table (Traffic tab) mixed its domains together: "/" on shop.test and on admin.shop.test was one row with one average. Each domain's pages are now counted apart, with a Domain column and a filter when the project has more than one, and the summary on the project's page names the domain of a slow page.
- A Laravel, Symfony, Rails or Django app that builds its assets with Vite or React was called "Vite" or "React" in Parts and other lists; it's now named by its framework.
- Health checks asked every running part for "/" every 15 seconds. Next.js in development keeps about a megabyte for each page it renders, so a dev server left on for a day could reach 12 GB. Devtop now only connects to the port every 15 seconds, and asks for a page when the part starts, when you open its project and every 10 minutes (once a minute for a health path you set), with a few quick repeats to confirm a problem.

### Changed
- **Evener everywhere.** Buttons, fields, dropdowns and tags side by side are the same height and level on every screen, dropdown text matches button text, cards side by side have headers of one height, and links are one blue. Sizes are now decided in one place, and tests fail when a screen goes its own way.
- **The Mac's figures open Overview**, above your projects.
- **Faster and lighter.** A screen left open uses a small part of what it did (Overview, Processes and Network about a fifth to a tenth of the processor time), and Devtop with its window hidden next to none. Pages show their top at once and fill in below. Figures change without rolling digits.
- Jobs tells Laravel's own schedule apart from the tasks Devtop runs.
- On Servers and History the figures come first, then the controls (List and Map; project, range and Export), as on Domains.
- **Clicking a server, agent or process shows it beside the screen you're on**, instead of taking you to the Processes table. The panel suits what you clicked: a server has its addresses, Open, Logs, Restart, Stop, CPU and memory, and its project; a container shows the container; an agent shows what it started. It follows a server through a restart and says so when it stops. Click the row again or press Esc to close it; "Show in Processes" goes to the full list.
- Request flow splits a saved project into its parts by the ports each part owns, so parts that run from the same folder tree (an identity server at the root, a portal in apps/) show as separate apps, and the address column widens to fit full domain names.
- test_domain notes a redirect to another of Devtop's local domains (a sign-in page on auth.shop.test for signed-out visitors) as an OK line saying where it goes, without the query, instead of saying nothing. A redirect to localhost still fails.
- trust_devtop_ca works for PHP and Python parts too, through the part's environment only: PHP gets PHP_INI_SCAN_DIR adding a Devtop folder whose .ini points curl.cainfo and openssl.cafile at a bundle of the system's roots and Devtop's certificate authority (php.ini is never edited; Herd's PHP, which ignores PHP_INI_SCAN_DIR, gets its own HERD_PHP_<version>_INI_SCAN_DIR with Herd's folder kept first), and Python gets SSL_CERT_FILE and REQUESTS_CA_BUNDLE naming the bundle. The bundle is refreshed when a part starts and when the authority is made again. The answer says what was set for each runtime; false takes all of it off.
- `devtop mcp` replaces itself after Devtop is updated: at the next message, when no tool call is running, it tries the new program, runs it in its place on the same connection (with what the app agreed to, its subscriptions and the cursors it handed out), answers that message and tells the app its tools changed, so the app fetches them again. The note to reconnect appears only when that isn't possible, such as a program overwritten in place, which macOS won't run.
- The cursor that start_project, stop_project, restart_project and wait_for_problem return says what it means: "no problems recorded since 11:48:31" or "last problem 11:50:02, in shop · web", and how many were recorded after it. The cursor itself is unchanged.
- wait_for_problem no longer reports a project as quiet while it is still coming up: "No new problems" names the parts Devtop started whose port isn't accepting connections or whose health path doesn't answer yet. start_project and restart_project say the same of a part whose port is open but whose health path doesn't answer, and of parts still running but not answering when their ports don't open in time.
- `devtop mcp` refuses a tool call with a field the tool doesn't have, naming it and the fields it takes, instead of ignoring it and answering as if the change was made. This happened to agents whose list of tools was older than Devtop.
- Request flow keeps its projects in name order instead of busiest first, so the map stops reshuffling as CPU use moves, and labels a part by the name it was saved under.

### Added
- **Smoke checks.** `set_smoke` saves a list of addresses a project should answer, each with the answer expected (a status such as 200, a class such as 2xx, or "redirect to /login"), in Devtop's own project list, never in the project's files. `smoke_project` asks each once without following redirects, trusting Devtop's certificate authority for HTTPS on its local domains, and gives a ✓ or ✗ line with the status and where a redirect points (host and path only). project_health runs them too while the project is running.
- `wait_for_mail` waits for an email to reach Devtop's mail catcher (to, subject and from filters; 30 seconds by default, at most 120) and returns it as soon as it arrives, with its links. read_mail filters by subject and sender as well as recipient, shows a verification code when a message has one, and both end with a cursor so mail sent before the next wait isn't missed.
- connect_mail recognises apps that send through a provider's HTTP API (Microsoft Graph, Resend, Postmark, SendGrid, Mailgun, Amazon SES and others) from their setting and package names. When the app can also send over SMTP (a transport setting, a MAILER_DSN, nodemailer, Laravel's MAIL_MAILER), it names the exact setting to switch; when it can't, it says plainly that Devtop's catcher can't receive that mail and gives the provider's usual way to test without real inboxes. Values are never shown.
- A part can start after a part of another saved project, written as `project:part` with the project's name as list_projects shows it (an app after the identity server another project runs). Starting the app (start_project, the window's Start, or devtopd at login) starts that part first when it isn't running, or waits for it when it is starting, and start_project says so. Stopping a part other projects start after still stops it, and says which projects start after it. list_projects shows both directions. A name that isn't saved, a project name two saved projects share (give its folder instead) and parts that wait for each other across projects are refused; removing a part or a project takes it off the other projects' lists, and says so.
- update_project changes several parts in one call: `parts` takes a list of changes (each with the fields one part takes), applied in order and saved together. Everything is checked first, so when one change can't be made nothing is saved.
- update_project removes a running part when given `stop: true` with `remove`: it stops the part the way stop_project does, waits until it has exited, then removes it. Without it, the refusal mentions the flag.
- add_domain takes `routes`, paths sent to another port or address as a production Caddy setup does (`[{path: "/efaas/logout/*", port: 3025}]`), also in each `domains` item, and lists them in its answer. A path covers itself and everything under it, and the longest match wins.
- A new switch_to_domain tool moves a project's env settings from localhost:<port> to the port's local domain: every setting in its parts holding that port becomes https://<domain> with its path and query kept, settings for other ports are left alone, and each file is copied to Devtop's folder first. Without `apply` it is a dry run. Answers name settings and files, never values, and list the redirect URIs to register with a sign-in provider in their new shape.
- Parts can have more ports than their main one (an identity server's admin console beside it), counted wherever ports are claimed, and can start after other parts (`after`) or once a port answers (`wait_for_port`), each waited for until it is ready, up to a minute. The stack editor has columns for both; devtopd's auto-start follows the same order.
- project_health checks that each part's command can be found on the PATH Devtop starts it with, and that the project's database accepts connections. Databases are found under any URL key (DB_URL, *_DATABASE_URL, POSTGRES_URL), in any postgres:// or mysql:// value, and in PGHOST/PGPORT/PGDATABASE.
- `devtop mcp` tells an agent, when it connects, about the folder its session is in: a saved project's parts, ports and domains, with a reminder to run it through Devtop rather than a dev server in a shell, or, in a project folder that isn't saved, that add_project can set it up. Its instructions also say when to reach for Devtop (running an app, ports, local domains, crashes, logs, mail, .env, databases, tests).
- add_project and update_project set a part's own environment variables (`env`, null removes one; names only in answers) and `trust_devtop_ca`, which lets a Node part's server code trust Devtop's local HTTPS through NODE_EXTRA_CA_CERTS, and says what a PHP or other part needs instead.
- A domain test fails when the domain sends the browser back to localhost (an app that still thinks it lives on its port), and test_domain names the env settings that still point there.
- connect_mail edits the mail settings an app already reads, in the env file that wins (.env.local before .env), learns their names from its code when no file has them, writes nothing when it can't tell, and says when mail goes through a provider other than SMTP. The window's Send Its Mail to Devtop does the same. add_domain takes several domains at once and lists the settings that still point at the port.
- add_project suggests the local domains the Domains screen would (name.test for the front end, api.name.test for the API), as add_domain calls to make once the developer agrees.
- `devtop mcp` says under each answer when Devtop has been updated since the app connected to it, and how to reconnect for the new tools.
- `devtop mcp` can set a project up and work in it the way the window does. New tools: add_project, update_project and remove_project (Devtop works out the parts and ports, checked against the port registry); add_domain, remove_domain and test_domain; connect_mail; check_env and fill_env_from_example (key names only, never values); run_tests and last_test_results; read_dumps; project_health (with pending Laravel migrations); list_jobs and retry_failed_jobs; list_databases and query_database (read only).
- A Laravel app whose queue isn't run inline gets a queue worker part when it is added, and one that schedules commands gets a scheduler part (`php artisan schedule:work`).
- Request flow has a legend under it, naming the colours it shows: public, local domain, localhost, this Mac only, open to the network, and lines carrying traffic now. Databases are drawn in a neutral colour, so their edge no longer looks like the orange "open to the network" warning.
- Request flow boxes the parts of one project together under its name, and shows which part calls which, read from the addresses in each part's settings (API_URL=http://127.0.0.1:8010 or NEXT_PUBLIC_API_URL=https://api.shop.test leads to the part answering there).
- **Tests on a project's page.** A new Tests tab finds how each of the project's apps runs its tests (PHPUnit, Pest, Laravel, Vitest, Jest, pytest, Go, Cargo, Swift, RSpec or Rails), or uses the command you set, and runs them with the output showing as it goes. It then shows how many passed, failed and were skipped, and each failure with its message and file and line, which opens in your editor. Run Failed Again runs only the tests that failed. From the terminal, `devtop test` does the same, and `--failed` re-runs only the last failures.
- **Agents hear when something breaks.** The new `wait_for_problem` tool waits until a part of a project crashes, stops unexpectedly or prints a new error, then says what happened: the error with the lines around it and the likely cause, such as a taken port or missing packages. Agents call it after starting a project or changing its code, instead of reading the logs over and over; the cursor it returns means nothing in between is missed. Each project's recent problems are also an MCP resource that apps can subscribe to, and Devtop tells them when a new one arrives. A long wait never holds up the agent's other requests, and it ends when the agent cancels it.
- **Upgrade a database server.** "Upgrade…" on one of Devtop's own servers moves it to a newer PostgreSQL, MySQL, MariaDB or Redis that Homebrew has, on the same port, so projects' .env files keep working. Every database is backed up with the old version, restored into the new one and checked table by table; Redis copies its data folder. The old data is kept, so you can Roll Back or Delete Old Data later, and if any step fails the old server comes back as it was, with the step and the tool's error shown.
- **Fill missing .env values.** Settings whose value lives in 1Password (an `op://vault/item/field` reference in .env.example, `.env.devtop` or the `secrets:` list in `.devtop.yaml`) get a Fill from 1Password button on the Health card; 1Password asks for Touch ID and the values go straight into .env. To pass settings to a teammate, Share Secrets encrypts the ones you tick into `.env.devtop.enc` with a passphrase, and Import Secrets fills only what's missing, showing every key first and replacing a value you already have only if you tick it. From the terminal: `devtop env fill`, `devtop env share` and `devtop env import`.
- **Look inside a database.** Browse on a project's database (or Services › a server's ⋯ › Browse) opens its tables: rows 500 at a time, a WHERE filter, sorting by any column, NULLs shown as NULL, and a Query tab for SELECT, WITH, SHOW and EXPLAIN. Copy or save the result as CSV, or right-click to copy a value or rows. It is read only twice over: only queries that read are sent, and the connection itself refuses changes.
- **The agents a session started.** An Agents card for Claude Code lists the agents it has working for it: what each was asked to do, whether it is still working and for how long, and the worktree it works in with its changed files and commits. The session counts as working while any of them is. Devtop reads Claude Code's short note about each agent, never the conversation.
- **Fix with Agent.** When a part crashes, or from a project's ⋯ menu, hand the problem to Claude Code, Codex, Gemini CLI or OpenCode, with its log and the project's details. It works in the project folder while Devtop shows each step; at the end you see every file it changed, with the diff (`.env` values masked), and keep the changes or undo them in one click. Devtop snapshots the project before and after, `.env` files included, without touching your branch or staging. Past fixes are on Agents.
- **A first start that knows your Mac.** Setup opens with what Devtop found (PHP and Laravel, JavaScript, Python, mobile, containers, database servers, coding agents, local models), each with the evidence, and turns on what helps with it. Sites linked in Herd and Valet are found too. One more step connects your coding agents. On a Mac with no database server it offers to make one, and without Homebrew it says what Homebrew would add and runs its installer in Terminal on request: Devtop itself needs neither Herd, DBngin nor Homebrew.
- **Scheduled tasks.** On a project's Jobs tab (now on every project), run a command every few minutes, hourly, daily, on weekdays or weekly: in a login shell, in the project or one of its apps, optionally only while the project runs. A time missed while the Mac slept runs once when it wakes (or is skipped, if you prefer). Each task keeps its last 20 runs and output; a failure sends a notification that opens the task. Ready-made tasks come from the project: its package scripts, `model:prune`, Sanctum's token cleanup, Django's `clearsessions`, `git fetch`.
- **PHP dumps in Devtop.** Switch on Catch Dumps on a PHP project's Dumps tab and `dump()` calls from the parts Devtop starts arrive there instead of in the page or JSON, with the request or command they came from and a link to the line in your editor. Nothing in the project changes; with Herd it also reaches `artisan serve` inside `composer run dev`. Listens on 127.0.0.1:8139.
- **Database servers of Devtop's own.** Services › New Server sets up PostgreSQL, MySQL, MariaDB or Redis, any version Homebrew has, several side by side: Devtop installs the version if needed, gives it a free port and its own data folder, signs in as `postgres` or `root` with no password on 127.0.0.1 only, and shows the settings for a project's .env. Each runs as your own LaunchAgent, so it keeps running when Devtop quits, and can start at login. Projects start them like any other server. Neither DBngin nor `brew services` is needed; both are still shown when you have them.
- **Xdebug for one part.** A PHP part's ⋯ menu restarts it with Xdebug (step debugging on port 9003, `PHP_IDE_CONFIG` set for PhpStorm), and back without it. With Herd's PHP, Devtop loads Herd's own Xdebug for that process only; Herd's settings are untouched. With Homebrew's PHP, Devtop builds Xdebug once with its pecl (after asking) and loads it for that process only, without adding it to php.ini.
- **SSH.** A new screen lists the servers in `~/.ssh/config` (with `Include`d files), whether each answers and how fast (without logging in), one click into your terminal, and your public keys to copy. **Forward** brings a server's database or any port to this Mac as a part of a project, so the tunnel starts, stops, reconnects and is health-checked with it.
- **Settings backup.** Settings › Data saves projects' stacks, local domains, scheduled tasks and preferences to one file, with home-folder paths that fit another Mac. Restoring shows what it will add and change first, and keeps a copy of your current settings.
- **Coding agents run your projects.** `devtop mcp` serves Devtop's tools over MCP: list projects, start, stop and restart them, read their logs, find problems (and why a part didn't start), list ports and who uses one, pick a free port from the registry, stop a server inside a project folder, list domains and recent requests, read caught mail with its links, and save a git checkpoint. The **Agents** screen connects Claude Code, Codex, Cursor, Gemini CLI, Windsurf and VS Code in one click, keeping everything else in their settings (and a copy of the file as it was); Copy Settings gives the entry for any other app.
- **Monorepos are understood.** A project made of several apps (api/ and web/, portal-backend/ and portal-frontend/, apps/*) is one project: Devtop reads each part's own .env for its database and mail, suggests a stack with one part per app instead of the root's `concurrently` or `turbo` script, and writes settings into the part that uses them. Apps that share a folder with a compose file or deploy/ but have no git of their own are grouped too.
- **Health checks each app of a monorepo**: its own .env against its .env.example, its packages, its app key and its runtime version, named after the app, with fixes that run in that app's folder.
- **Public links name their port.** When a project answers on more than one port, Add › Public Link lists each app and port (frontend first); the share sheet says which localhost port it shares and whether its requests are recorded (they are when a Devtop domain points at that port). At a glance lists every domain and the project's public links.
- **A Parts card** on a monorepo's page: each app with its framework, ports, domain, database and where its mail goes, with "Send Its Mail to Devtop".
- **Two logos** for a project built on two frameworks (Next.js with Laravel).
- **Why there's no traffic.** When a project's Pages are empty, Devtop says which settings call the raw port instead of the domain (`API_URL` in `web/.env.local` calling `127.0.0.1:8010`).
- **Mail, easier to set up and read.** The empty inbox shows the host, port and ready-to-copy settings for Laravel, Node, Rails, Django and plain .env. Headers are a decoded table with copy buttons; Source picks out header names and part boundaries.
- **Keys for tables.** ↑ and ↓ move through Processes, Services, Mail and a domain's requests; Return or Space opens the selected one (its details, logs, the mail, or the request); ⌫ stops a process or deletes a mail.
- **Click a figure to filter.** On Servers, Your servers and Reachable show only those; on Processes, CPU, Memory and In your projects do the same. Click again to show everything. The search field shows the filter, and `is:project` is a new search term.
- **Notes you can act on.** "Worth a look" notes on History and Storage have a button: Show Project, Show Processes, Show Its History, Show in Finder or Copy Command.
- **A compact layout**: tighter cards and table rows, from View › Compact (⌥⌘0) or Settings › General.
- **Each project's own request map** at the top of its Traffic tab: its addresses, the app and the databases it uses.
- **New Project starts from what you build with.** Setup asks which frameworks you use, with the ones in your projects already ticked; New Project shows those first and the rest under All Starters. Change them in Settings › General. New starters: Nuxt, SvelteKit, React Router, NestJS, Symfony, Django, Rails and Go. **Custom command** runs any generator you type and still gives the project its port, address and stack.
- Devtop remembers more of how you left it: Mail's reader view, each project's tab, History's range, whether the Processes inspector opens, and Mail's list width, which you can now drag.

- **Since yesterday**: the first time you open Overview each day, one line for each thing that changed while you were away: failed jobs, certificates about to expire, a disk that filled up, branches behind their remote (as last fetched; Devtop doesn't fetch) and updates for ngrok and cloudflared. Hide it until tomorrow with ×.
- **Checkpoints for uncommitted work.** When a running project has 40 or more uncommitted files, Overview offers to save a checkpoint: a copy of every changed and new file kept in git (under refs/devtop/checkpoints/), without committing, staging or switching anything, and never pushed. Also in an agent's ⋯ menu. Devtop shows the command that puts the files back.
- **Slow builds say why.** On Overview, a build or test that took much longer than usual says what else was running: another build at the same time, or a busy app or project. History now also keeps which apps outside your projects were busy each minute, so it can name them (Xcode, say).
- **Projects start their databases.** Starting a whole project first starts the database servers its .env files name, when they are set up in Devtop, DBngin or Homebrew but stopped. A project with containers says so when Docker Desktop is paused, instead of failing.
- **Ports two projects share.** Overview notes when two saved projects start on the same port, with a button that moves the stopped one to a free port (and its .env, after you look at the edits). Moving a project to another port never picks a port another saved project uses.
- **Start from a domain.** A domain with nothing listening has a Start button in place of Open when a saved part starts on its port. When none does, the button opens the project's stack with a new part on that port, so you can say how it starts.

### Fixed
- A project's page says Running only when one of its servers is up, not when an agent or a shell is working in its folder.
- Starting a project right after its parts were changed outside the window starts the new parts, not the ones read before.
- Stopping a project also stops a part Devtop still runs under a name the project no longer has, and list_projects shows such a part; workers without a port show whether they run.
- A dev script that pins its own port (`next dev -p 4300`) is run as it is instead of being given the port a second time.
- A Laravel API whose views load no built assets is no longer told to install its JavaScript packages.
- run_tests names the apps that have no tests set up.
- Projects added or changed outside the window (by `devtop mcp`, the command line or by hand) show up within seconds, and starting one the window hasn't read yet works; saving in the window no longer writes over them.
- Request flow shows each part of a project as its own app (a Laravel API and a Next.js front end, say), with each address leading to the part that answers it and each database linked to the part whose .env uses it, instead of one app named after the first server.
- Connections made straight to devtopd's ports (127.0.0.1:8180 and :8143), as tunnels and the link gate do, no longer hang once the network helper is updated: ports 80 and 443 are forwarded to devtopd on Devtop's own address instead, where it now listens too. Devtop asks to update the helper in Domains › Setup.
- Database upgrades: a PostgreSQL database that doesn't allow connections now stops the upgrade before anything changes, by name, instead of being left behind.
- Database upgrades to MySQL 8.4: users with a default role and accounts given ALL PRIVILEGES on 8.0 now carry over (SET_USER_ID becomes SET_ANY_DEFINER and ALLOW_NONEXISTENT_DEFINER, as MySQL's own upgrade does).
- Run Failed Again runs everything when one of the earlier failures can't be picked out by name (a Swift Testing test known by its display name, a file that didn't load), so it can't stay failed forever.
- pytest is found in a project whose own virtualenv has it, without a config file; Pest failures no longer start with the test's name glued to the message; Jest test files are shown relative to the project.
- The database browser also checks functions called through quoted names, and refuses `pg_sleep`, statistics resets and advisory locks.
- Test runs set `CI=true` only for Jest and Vitest, so Playwright and other runners behave as they do by hand.
- A saved project that can't be read (edited by hand, say) no longer hides the others; the file as it was is kept beside it as `stacks.json.unreadable`.
- .env: an app folder (or its example file) linked to somewhere outside the project is refused with a clear message instead of being written through.
- .env: a quoted value that never closes properly no longer swallows the lines after it; a team secrets file that sets the same setting twice is refused; a value holding a line or page separator is refused by name while the other settings are still written; a byte order mark is no longer read as part of the first key.
- Database upgrades: MySQL and MariaDB grants are applied after the databases are restored; MySQL 5.7 and early 8.0 servers with users of their own can be upgraded; an upgrade to MySQL 8.4 or later names the users that sign in with mysql_native_password and stops before changing anything.
- Database upgrades: rows are counted in the backup's own snapshot (PostgreSQL), or with writes paused while each database is backed up (MySQL, MariaDB), so an app writing during the backup no longer fails the check; a mismatch names the tables that differ.
- The database browser only runs one statement that reads: queries with comments, `$`-quoting or backslashes are refused (PostgreSQL and MySQL read them differently), the mysql client's own commands are off, server functions with side effects are refused, filters can't reach past their WHERE, and results stream with a cap. A result that arrives after you picked another table is dropped, and sorting follows the column you clicked even when two share a name.
- Writing .env no longer empties a file it can't read or that isn't UTF-8; nothing is written and the reason is shown.
- Filling .env from 1Password lists every vault, item and field and asks first, in the app and in `devtop env fill` (`--yes` to skip). It's no longer part of Set Up Everything, a vault a project hasn't used before is pointed out, and references found only in `.env.example` get a warning.
- A .env or app folder that links outside the project is no longer written through, and a team secrets file with a strange setting name or a folder outside the project is refused.
- Multi-line values (such as private keys) are read and replaced whole; a key written twice is replaced everywhere it appears; `export` and Windows line endings are kept.
- Sharing asks before replacing an existing `.env.devtop.enc`; `devtop env import` without a terminal needs `--yes`; Import and Share Secrets can't be cancelled halfway through writing.
- Upgrading a stopped database server whose port another server answers no longer backs up the wrong server; a server only counts as started when its own process answers.
- Roll Back still works after Homebrew's clean-up, and `brew upgrade` no longer moves Devtop's other servers on the same formula.
- Upgrades keep PostgreSQL owners and template databases, MySQL and MariaDB users, grants and events, compare row counts table by table, and accept any database name.
- Devtop won't quit in the middle of a database upgrade; an upgrade cut short is put back on its old data, and an empty data folder is never made beside kept data.
- `wait_for_problem` no longer misses a part that crashes or logs an error while `start_project` or `restart_project` runs: the watch starts with `devtop mcp`, and start, stop and restart answer with a cursor to pass as `since`.
- Parts started at login by devtopd, or before Devtop was relaunched, are no longer reported as "Stopped unexpectedly" when Devtop stops them, and their real crashes keep their exit code.
- Run Failed Again counts test by test, and works for PHPUnit and Pest names with `/`, `#` or `@`; Create React App tests no longer hang (test runs set `CI=true`); results from runs finishing together are no longer lost.
- The agent list runs git only for agents that are working, and checks less often once they're done.
- An agent's worktree kept inside a project (such as `.claude/worktrees/…`) is that project's work, not a project of its own on Projects.
- **Restarting a part works the first time.** Starting a part straight after stopping it (Restart, `restart_project`, `devtop stop` then `devtop start`) could do nothing: Devtop still saw the old server on its port, especially with its window closed. It now asks the port itself, and waits for a part that is still exiting.
- A part that can't start because its file or command is missing says so ("missing_file.py doesn't exist", "pnpm isn't installed"), in find_problems, its error lines and `devtop start`, which now names the parts that didn't open their port.
- `free_port` starts from the "Next free" ports in your PORTS.md, so new ports follow the registry instead of filling old gaps, and never offers a port below 1024. `recent_requests` takes a domain written as a URL.
- **Public links to a Devtop domain load again.** ngrok was told only a port, dialled `localhost` as [::1] and got "connection refused" (ERR_NGROK_8012); and while ports 80 and 443 are forwarded, Devtop's proxy port doesn't take connections straight to 127.0.0.1:8180. ngrok, cloudflared and the password gate now dial the address that answers: 127.0.0.1, [::1], or the domain's own address on port 80.
- Mail and SSH can be switched off in Settings › Modules (Mail was missing from the list).
- Moving a project to another port, and agents asking for a free port, never pick a port Devtop itself uses (mail 8135, dumps 8139, local domains 8143, 8153, 8180).
- **Long replies from devtopd arrive whole.** Replies over about 8 KB (such as the request log once it filled up) were cut short, so `devtop domains log` and the request list failed to load.

- A public link that sends one site's name (ngrok's `--host-header`, cloudflared's `--http-host-header`) is shown as that site ("api.portal.test is public at …") rather than as Devtop's port 8180.
- History's Builds and tests figure says which period it counts ("none in the last hour · 260 in 30 days"), so it agrees with the 30-day table below it.
- Agent sessions no longer list the temporary ports (49152 and up) that language servers and test runners take.
- Overview's "Worth a look" offers Stop only where stopping helps (a tunnel or a runaway process); port notes get Inspect.
- Settings › Sharing showed an ngrok update as "3.39.14,joWxA3PX…": the build code Homebrew adds to cask versions is left out.

- Installing cloudflared or ngrok without Homebrew now says why it can't, with buttons to get Homebrew or download the tool, in the share sheets and in Settings › Sharing. When `brew install` fails, Homebrew's own error is shown instead of "try it in Terminal", and a Homebrew installed while Devtop is open is noticed.

- A project running a tunnel or proxy (ngrok, Cloudflare Tunnel, Caddy) is no longer shown as that tool: its own framework or language names it.
- History's notes only mention slow builds from the period shown, so they agree with the figures above them.
- New Project no longer says a framework needs node (or PHP, or Composer) when it is installed through nvm, Herd, asdf or mise: tools are found the way a terminal finds them. Starters, health fixes, package audits, Laravel jobs and branch previews now run with the terminal's PATH too, so they work when node or PHP only comes from ~/.zshrc.
- Opening Logs for a project with no captured output no longer quits Devtop.
- Logs find a monorepo app's own log files (portal-backend/storage/logs/laravel.log), and a stack part's Logs always include its folder's log files.
- Domains added in Domains or from a server card belong to the stack part on their port: the stack card shows them, its open button opens the domain instead of localhost, and the stack editor lists them. Saving the stack no longer removes them.
- The project's Open button opens the site's domain rather than its API's.
- The stack editor fits its window; its columns no longer run off both sides.

### Changed
- Old copies of .env are kept in Devtop's folder (the last five, readable by you alone), no longer as `.env.devtop-backup` in the project.
- Team secrets passphrases need 12 or more characters and refuse obvious ones; Share Secrets can suggest a strong one.
- Values written to .env use single quotes whenever they can, and double quotes only for a quote or line break.
- Devtop's MCP server runs at most 16 tool calls (4 waits) at once and runs tools that change things one at a time; it refuses subscriptions to unknown resources and a second call with an id that is still running.
- Project tab shortcuts are ⌥⌘1–⌥⌘7 in the order the tabs are shown (Overview, Health, Jobs, Tests, then Dumps, Traffic, Snapshots).
- Run Failed Again is hidden when the earlier failures can't be picked out one by one (a test file that didn't load, say); `devtop test --failed` runs all the tests then.

- **A calmer Overview.** The figures are neutral and turn amber or red only when something needs you; the update note is one line; paused Docker ports are one row; "Worth a look" appears only when there is something to look at. Beside the servers are your projects (start or stop each one) and your agents, and below them the most recent builds and tests, with slow runs marked.
- **Cards use the whole width.** Projects shows running and stopped projects in one grid; a single running agent or project fills the row instead of half of it. Domains › Setup lists its checks as rows, so there is no gap at any window size.
- **One look for controls.** The toolbar, the Overview's tunnel note and the Settings tabs use the same square icon buttons; Settings buttons follow Devtop's own style. Section titles and their "All …" links share one size and colour.
- **Fewer obvious notes.** "All is well" lines, the most-CPU and memory-peak notes on History, and Storage's "can be freed" line (unless space is short) are gone; projects with under 3 minutes in a week are left out of Time per project. Servers shows its map switch only when there is a map to show.
- **Every page looks the same way.** Lists are one card with their title inside and column headings: Storage's cleanup, caches and project folders; Domains (one table instead of a box per domain); Servers' services, containers and other apps; Network; suggested stacks; time per project; agents' sessions and leftovers; Ollama models. "Worth a look" is the same card on every page, "Show All" is the same button, and Settings and Mail use Devtop's own menus.
- **Less on screen.** Explanations moved into tooltips; one filled button per page (Domains' Open and the project page's database setup are now outlined or icons); Mail's reader keeps Open and Delete as icons, with "How to Connect" and "Delete All" in its ⋯ menu; agent cards use the same icon actions as project cards; notes about many projects say "9 projects" and list them on hover.
- **A project's page has tabs**: Overview, Health, Jobs (Laravel projects), Traffic and Snapshots. Overview keeps the stack, its load and a Status card with one line each for health, jobs and pages; a dot on a tab marks something to look at.
- **An Add menu on a project's page** for a service, a local domain, a branch preview, a database snapshot or a public link. Anything that can't be added yet says what it needs.
- **Health lists its checks** straight away; Show Less folds them to one line.
- **Groups are a row of chips** on Projects, each with how much of it runs and one Start or Stop; right-click to edit.
- **Settings › General is grouped** into General, Notifications and Databases.
- **One name for notes**: "Worth a look" on every screen.
- The phone sheet shows the HTTPS option even without a local domain, and says what it needs.
- **Every screen fits a narrow window.** Tables drop their least important column (usage, container status, traffic totals) rather than run off the edge, Services puts the chosen service's details under the table, Mail's reader moves its buttons under the view switch and shows them as icons, and figure lines show as many facts as fit.
- **Processes opens its inspector when you select a process**, so the table keeps its full width until then.
- Project cards leave out chips that don't fit instead of squashing them, with a "+n" chip that names them on hover, and show two to a row on a narrow window.
- Servers has its List and Map switch at the top with a line on what each shows; its service chips wrap.
- Storage's cleanup setting sits on its own row with what it covers under it.
- Saved requests line up inside their card like every other table, and table row actions share one width.

## [1.0.0] – 2026-12-07

Devtop 1.0: everything running on your Mac while you code, organised around your work, in one window, and now on your desktop.

### Highlights
- **Local domains with HTTPS.** Give any project a real address such as `https://shop.test`, with certificates Safari and Chrome trust, from its stack or the new Domains screen. Devtop serves them itself, beside Herd, Valet and Caddy. Based on LocalDock by Aseel Shareef, which is now part of Devtop.
- **Desktop widgets.** Five widgets in every size: Devtop (CPU, memory, disk and network, with your servers and what's worth a look), Servers, Projects, Agents and Worth a Look. Click one to open that screen in Devtop.
- **Light, dark or the system's**, switched from Settings or the View menu.
- **A shorter sidebar.** Overview; Work (Projects, Agents); Running (Servers, Domains, Services); This Mac (Network, Storage, History, Processes). Stacks, Ports, Docker, Sites, Databases, Homebrew services and Process Tree now live inside these, and each thing is shown once.
- **Screens sum themselves up**: a strip of figures at the top and plain notes on what is worth knowing, such as memory well above a project's normal, a stopped database a project needs, a big upload or a disk that is filling up.
- **Projects and Agents show real numbers**: CPU and memory gauges, 24-hour history, ports, processes and what each coding agent started.
- **A new, solid design**: one flat window colour, cards with a fine border, buttons that say what they do with an icon and a label, status tags with a coloured dot, and tables with column headings and row actions. Services is a table beside the chosen service's details, every project has its own page, and Overview opens with a map of your stack.
- **About and Software Update are Devtop windows**, and the menu bar panel shows what is worth a look.
- **Your projects look after themselves.** Devtop picks free ports for a new project, tells you when a server crashes (with Restart and Show Logs right in the notification), checks each server answers, shows a project's logs as one view with links to the file and line, creates and backs up its database, checks its .env and tool versions, shares it through a temporary public address, and runs it from the menu bar or the command line. No PORTS.md needed.

### Added
- **No port list needed.** Without a PORTS.md, Devtop keeps the list from your saved projects, picks free ports for new ones (away from ports already in use and ports macOS keeps, such as 5000 and 7000), and can export it as a PORTS.md from Settings › Port Registry.
- **Port clashes, fixed in one click.** When a part can't start because something else holds its port, its row says what, with Stop It and Start (for a server Devtop started) or Use Another Port.
- **Crash alerts.** A server Devtop started that stops unexpectedly gets a notification with its last line of output, and Restart and Show Logs buttons; the project card and its row show the crash and its exit code. Settings › Notifications can turn it off.
- **Health checks.** Each running part is checked every 15 seconds: an HTTP request to its health path (Laravel 11's `/up` is found by itself; any path can be set in the stack editor) or a plain connection. A tag shows the status and response time, and a notification says when a server stops answering. A part that started but never listened says so.
- **One log view per project**: every part's output together with a tag for each, or one part at a time. File paths with line numbers in errors and stack traces (PHP, Node, Python, Go, Rust…) open in your editor at that line, and a button jumps to the next error.
- **Databases for a project.** Its page shows the database its .env names and whether it exists, with Create (on DBngin, Homebrew or any running MySQL or PostgreSQL server), Back Up, Restore (a copy is taken first) and the .env lines to copy or add. Services › ⋯ › New Database too.
- **Env check.** A project's page compares its .env with .env.example (Create .env, Add Missing Keys with example values, `php artisan key:generate` for Laravel) and the Node, PHP, Python, Ruby and Go versions it asks for (.nvmrc, engines, composer.json, .python-version, go.mod, .tool-versions…) with the ones installed, each with the command to fix it.
- **Share a server** through a Cloudflare quick tunnel: a temporary public https address to copy, stopped with one click or when Devtop quits. Devtop offers to install cloudflared through Homebrew if it's missing, and says once that anyone with the address can reach the server.
- **Projects in the menu bar**: each saved project with its state, crashed or failing parts, and Open, Editor, Logs, Start and Stop.
- **`devtop status`, `start`, `stop`, `open` and `logs`** run your saved projects from the terminal, with `--json` for status and `-f` to follow logs.
- **Domains**, a new screen and module: names such as `shop.test` and `*.shop.test` for your projects, served by Devtop on this Mac with HTTPS from its own certificate authority. Based on [LocalDock](https://github.com/aseelsharyf/localdock) by Aseel Shareef.
  - **Set up once**: Devtop starts devtopd (its local proxy, running as you, at login), installs a small network helper (one password prompt) and trusts its certificate authority for your user (another). Remove it all from Domains › Setup.
  - **Beside Herd, Valet and Caddy**: Devtop's names resolve to their own loopback address, 127.77.0.1, and get one resolver file each, so `/etc/resolver/test` and whatever listens on 127.0.0.1:80 and :443 are left alone.
  - **Any target**: a project's port, a container, a machine on your network or a staging server (optionally accepting its self-signed certificate). Paths can go elsewhere (`/api` to another port), wildcards cover tenant subdomains, and WebSockets pass through over HTTP and HTTPS.
  - **HTTPS**: a certificate per domain from Devtop's authority, renewed automatically, or your own (mkcert's or a real one), checked before use. Domains › HTTPS shows each certificate's expiry and how to trust the authority in Firefox, Node and Python.
  - **Test a domain**: DNS, certificate, the app, HTTP and HTTPS, each with the fix for anything wrong, and a report to copy.
  - **Setup checks** with a fix for each, a live request log (Domains › Activity), a status page at https://devtop.test, and pages that say which project to start when an app isn't answering.
  - **Projects**: each stack part can have domains and HTTPS, shown and opened from its card; the menu bar panel opens servers by their domain; the ⌘K palette opens and tests domains.
  - `devtop domains` on the command line: list, add, remove, switch on or off, test, log, status, setup, trust and remove.
  - LocalDock's domains, projects and environments are brought over once, if it was installed.
- **Stacks** can start when you log in, set environment variables per part, keep other environments (another command or port, or a Kubernetes service through `kubectl port-forward`) and switch between them, and be added from any folder (Projects › Add Project). A project's `.devtop.yaml` (or `.localdock.yaml`) says how it runs and which domains it uses. Go and Rails projects are suggested too.
- **Pin projects** to the top of Projects from ⋯.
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
- **A page for each project**: click a project's name for its header (framework, domains, branch, ports, and Open, Editor, Terminal, Finder, Start and Stop), its live card, and an "At a glance" list leading to its stack, domains, databases, agents, git, processes and logs.
- **Your stack on Overview**: running projects and how they are reached (local domains, devtopd on 80 and 443) joined to the runtimes they run on, each with its frameworks and ports.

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
- **About and Software Update are Devtop windows** on the same background as the window. About is the icon, name, version and three buttons (Website, GitHub, Licences). Updates show each step in one window (checking, up to date, an update with its notes and What's New, downloading, ready to install, installing, errors); Sparkle still checks the signed feed, verifies each update's signature and installs it.
- **One segmented control.** Settings' tabs, History's time range, Processes' List and Tree, and the Agents timeline use the same outlined control: the chosen segment slides to a new choice and can be dragged from one segment to another.
- **Settings sits on the window's background**, title bar included. **Modules** are grouped like the sidebar (Work, Running, This Mac), one line each, with the full description on hover.
- The menu bar panel shows what is worth a look (the two most serious, and how many more), so problems such as a public port are seen without opening the window.
- The ⌘K palette lists screens in the sidebar's order, and its selection looks like the sidebar's.
- Why Is My Mac Slow fits what it finds, and the logs sheet is small when there are no logs to show.
- Settings › Data shows what Devtop keeps on this Mac (history, coding agent sessions, stacks, stack output), how much room each takes, and where it is. The welcome sheet and the module descriptions name the screens each feature is on.
- **One window, edge to edge.** The sidebar, toolbar and inspector show the same background as the content, so the window reads as a single surface in a window, in full screen, and in light and dark.
- **A tidier sidebar.** Overview sits on its own, then three groups: Work (Projects, Agents), Running (Servers, Services) and This Mac (Network, Storage, History, Processes). Each group folds away and remembers it. Overview, Projects, Agents and Servers (running containers) show live counts, and the CPU and memory graphs sit in a small card. ⌘1–⌘9 follow the new order.
- **The current sidebar item has a soft grey highlight**, with counts in small badges and a green dot while something runs. The highlight glides to the item you pick, and you can press and drag it up or down to another item, as with tab bars on iPhone. ↑ and ↓ still move through the items.
- **Calm, consistent motion.** Changing screens is a brief crossfade instead of a hard cut. Screens that read data first (Docker, Databases, Homebrew) show the same small loading line, and only if the wait is long enough to notice, so quick loads never flash a spinner; their content then fades in the same way everywhere. Sidebar groups slide open and shut under their heading. Nothing bounces, and Reduce Motion turns off the sidebar highlight's spring.
- **One toolbar on every screen**: the screen's name on the left, lined up with its content; Commands, Diagnose and Pause as labelled buttons; and a full search field beside them that stays put when the inspector opens. The inspector is a full-height column whose button moves over it while it's open. The process filter moved from the toolbar to the Processes table it filters.
- **A solid header.** The title and toolbar sit on a band of the window colour with a fine line under it, so content scrolls under it cleanly, and the title bar is no longer a black strip.
- Cards are one solid surface with a fine border; state shows in their tags and icons, not their outline.
- **Buttons say what they do**: the main action is filled with your accent colour, Start is filled green, Stop and Remove are outlined in red, and everything else is outlined. Fields, search boxes and dropdowns (History's project, the Filter menu, the watched server, a log's source) are outlined boxes the same height as the buttons beside them. Export CSV matches the range control beside it.
- **Better use of space**: project cards put their two 24-hour charts side by side, and heaviest processes beside what is worth knowing; agents sit three across on a wide window; Network's traffic bars and Storage's size bars stretch across their rows; and the builds table's recent-runs chart uses the rest of the row.
- Settings tabs all have one size, so nothing is cut off. Sheets that only show information close with Close.
- **Each screen's name lines up with its content** in the toolbar, and every screen starts the same distance below it (Processes sat higher).
- **Cards stand out in light mode**: a whiter pane with a fine edge and a soft shadow, where before they almost disappeared into the background.
- **Charts move smoothly.** Sparklines scroll as new readings arrive instead of redrawing, gauges sweep to their new value as their figure rolls over, per-core CPU bars and every usage bar ease to their new size, and summary figures roll from one number to the next. History crossfades between ranges. All of it is off under Reduce Motion.
- **The inspector's icon is larger**, so the process or server it describes is easier to recognise.
- **Demo mode is fuller and more believable**: a web shop with its API, a blog, a mobile app, a machine-learning API with a worker, containers, databases, local models, coding agents with a week of history, and stacks that aren't running, without every feature showing at once.

### Fixed
- The sidebar's highlight could vanish from the selected item (most often Projects or Agents) after a group was folded or unfolded.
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
