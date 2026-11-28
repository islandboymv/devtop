# Security

Devtop can stop processes, start commands from stacks you save, and read process details, so security matters.

## Reporting a vulnerability

Please **don't** open a public issue. Use GitHub's private reporting instead: **Security › Report a vulnerability** on this repository. You'll get a reply within a week.

Please include what you found, how to reproduce it, and what an attacker could do with it.

## What Devtop does and doesn't do

- It never reads other processes' environment variables, and from a project's `.env` it reads only database connection keys.
- It stops only processes owned by your user, after checking the process is still the same one (PID **and** start time).
- It never stops Docker itself, only individual containers, and asks first.
- It runs stack commands only after you save the stack, through your own login shell.
- It makes no network requests except: one request to a local server when you click **Check** or choose to watch its response time, the local Docker socket, and reverse DNS lookups on the Network screen.

Supported versions: the latest release.
