# Local domains

Devtop gives your projects real addresses on your Mac, such as `https://shop.test` instead of `http://localhost:4000`, with
HTTPS certificates that Safari and Chrome trust. Cookies, OAuth callbacks, subdomains and anything else that needs a
proper host name then work the way they do in production.

Local domains are based on LocalDock by Aseel Shareef, which is now part of
Devtop.

## Set up

Open **Domains** in the sidebar and click **Set Up Local Domains**. Devtop does three things, each only once:

1. **Starts devtopd**, Devtop's local proxy, as a background item. It runs as you, never as root, starts when you log in,
   and keeps your domains working while the Devtop window is closed.
2. **Installs a small network helper.** macOS asks for your password. The helper is the only part that runs as root (see
   below for exactly what it may do).
3. **Trusts Devtop's certificate authority** in your user's trust settings. macOS asks for your password again.

From the command line: `devtop domains setup` does the same, with `sudo` for the helper.

## Give a project a domain

- **Projects › ⋯ › Edit Stack**: each part with a port gets a Domains field (`shop.test, *.shop.test`) and an HTTPS
  switch. The domain shows on the project's card and opens with a click.
- **Domains › Add Domain**: any name to any address, such as a local port, a container, a machine on your network, or a
  staging server (`https://staging.example.com`, with **Accept any certificate** for self-signed ones).
- **Servers**: the link button on a server card offers a domain for that port.
- A project's own **`.devtop.yaml`** (or LocalDock's `.localdock.yaml`) can name its command, port, environment and domains;
  Devtop reads it when you add the project.

```yaml
name: shop
command: npm
args: [run, dev, --, --port, "4000"]
port: 4000
domain: shop.test
domains: [api.shop.test, admin.shop.test]
https: true
auto_start: true
restart_on_change: true   # restart when the code changes, for a process that loads it once
env:
  APP_ENV: local
```

A project of several apps lists them, each with its folder. New Project writes this for you:

```yaml
name: shop
https: true
parts:
  web:
    folder: web
    command: npm run dev
    port: 4100
    domain: shop.test
    after: [api]
  api:
    folder: api
    command: php artisan serve --port=8100
    port: 8100
    domain: api.shop.test
  worker:
    folder: api
    command: php artisan queue:work
    restart_on_change: true
```

`restart_on_change` switches on **Restart on code changes** for that app, so set it on each app that needs it. A project
you've already saved keeps its own switch.

### Names

- `shop.test`: exactly that name.
- `*.shop.test`: one more label, such as `tenant.shop.test` (not `a.b.shop.test`). The certificate covers `shop.test` too.
- Any other name works as well, such as `admin.mycompany.com`: Devtop answers it on this Mac only.

### Paths

A domain can send part of its traffic elsewhere: `/api` to `http://127.0.0.1:8100`, the rest to the app. The longest
matching prefix wins, and the path is passed on unchanged.

### Host header

For targets on this Mac, the app receives the domain it was opened with as the Host header, so multi-tenant apps see
`tenant.shop.test`. For remote targets, the target's own host is sent unless **Send the domain as the Host header** is on.
Every request also carries `X-Forwarded-For`, `X-Forwarded-Host`, `X-Forwarded-Proto` and `X-Real-IP`.

### WebSockets and hot reload

WebSocket upgrades pass straight through, over HTTP and HTTPS, so Vite, Next.js, Laravel Reverb and similar keep their
live connections.

## HTTPS

Devtop makes its own certificate authority on first use (ECDSA P-256, valid for 10 years). Its private key stays in
`~/Library/Application Support/Devtop/Domains/Certificates`, readable only by you. Each HTTPS domain gets its own
certificate, valid for a year and renewed 30 days before it expires. **Domains › HTTPS** shows them all, with **Renew All**.

The authority is trusted in your user's trust settings, not system-wide. Other tools:

- **Firefox** keeps its own list: Settings › Privacy & Security › Certificates › View Certificates › Import.
- **Node**: `export NODE_EXTRA_CA_CERTS=~/Library/Application\ Support/Devtop/Domains/Certificates/devtop-local-ca.pem`
  (Domains › HTTPS copies this line).
- **Python requests**: `REQUESTS_CA_BUNDLE` with the same file.

You can also use your own certificate (mkcert's, or a real one) for a domain: choose **Your own certificate** and pick
the certificate and key. Devtop checks that it hasn't expired, matches its key and covers the domain.

## Projects that start themselves

**Start this stack when I log in** on a stack makes devtopd start it once after you log in. Its output goes to
`~/Library/Logs/Devtop`, like any stack started from Devtop.

## Environments

A stack can keep other ways to run: a staging setup, or a **Kubernetes** service reached with `kubectl port-forward`.
**Use** swaps in an environment's parts while the stack is stopped; the setup it replaces is kept as **Default**, so
nothing is lost. An environment can bring its own domain, such as `staging.shop.test`.

## Activity

**Domains › Activity** lists the requests through your domains as they happen: time, status, method, domain and path,
and how long each took, with problems marked. Devtop keeps the last 1,000 in memory only. devtopd's own log is in
`~/Library/Logs/Devtop/devtopd.log`.

## How it works

```
Browser ── https://shop.test ──▶ macOS resolver: /etc/resolver/shop.test ──▶ devtopd DNS (127.0.0.1:8153)
                                                   answers 127.77.0.1
        ── 127.77.0.1:443 ── pf (helper's anchor) ──▶ devtopd HTTPS (127.0.0.1:8143)
                                                   certificate for shop.test, then ──▶ http://127.0.0.1:4000
```

- **Its own address.** Devtop's names resolve to `127.77.0.1`, an extra loopback address. Only ports 80 and 443 on that
  address are forwarded to devtopd, so Laravel Herd, Valet, a Caddy or Traefik container and anything else on
  `127.0.0.1:80` and `:443` keep working.
- **One resolver file per name.** `/etc/resolver/shop.test` sends just that name (and its subdomains) to devtopd. Devtop
  never writes `/etc/resolver/test`, which Herd and Valet use, and never touches a resolver file it didn't write; Setup
  tells you when another tool already owns a name.
- **devtopd** is a Swift program (SwiftNIO) that serves HTTP, HTTPS and DNS on `127.0.0.1` only, and a control API on a
  Unix socket in Devtop's folder that only you can open.
  devtopd is also what pages your app isn't answering, and serves https://devtop.test, a status page.

Settings for the address and the ports are in **Domains › Setup › Addresses and ports**.

## What runs as root

The helper (`/Library/PrivilegedHelperTools/io.github.islandboymv.devtop.helper`, a LaunchDaemon) accepts requests only
from root and the person who installed it, checked by the kernel (`LOCAL_PEERCRED`). It can only:

- write and remove files in `/etc/resolver` that start with `# Added by Devtop`;
- add the loopback alias (a `127.x.x.x` address other than `127.0.0.1`);
- load rules in its own pf anchor, `com.apple/250.DevtopForwarding` (macOS's `pf.conf` already includes every
  `com.apple/*` anchor, so `pf.conf` is never edited), forwarding ports 80 and 443 on the alias to ports 1024 and above.

It never runs commands it is sent, and it never changes certificate trust: trust is set for your user, with your password.
After a restart it puts the alias and the rules back. Its log is `/Library/Logs/Devtop/helper.log`.

## Command line

```
devtop domains                          your domains, where they go and whether the app answers
devtop domains add shop.test 4000       add one (HTTPS by default; --http for plain)
devtop domains add api.test 8100 --path /billing=http://127.0.0.1:8101
devtop domains test shop.test           DNS, certificate, app, HTTP and HTTPS, with the fix for anything wrong
devtop domains log [shop.test]          recent requests
devtop domains status                   what is set up and what isn't
devtop domains setup | trust | restart | stop
devtop domains remove [--all]           take local domains off this Mac
```

## Troubleshooting

- **Test it.** The stethoscope on a domain card (or `devtop domains test shop.test`) checks each step and says what to fix.
- **"isn't answering"**: the app behind the domain isn't running. Start it from Projects.
- **macOS finds the name elsewhere**: another tool has a resolver file or a hosts-file line for it. Setup names it.
- **Browser warns about the certificate**: Domains › HTTPS › Trust. Firefox needs its own import.
- **`dig` doesn't see the name**: `dig` skips `/etc/resolver`. Use `dscacheutil -q host -a name shop.test`.
- **https://devtop.test** is a status page that is always there once local domains are set up.

## Removing it

**Domains › Setup › Remove Local Domains** (or `devtop domains remove`) takes away the resolver files, the forwarding, the
alias, the helper, the trust setting and devtopd. Your domains and certificates stay unless you also tick **Also delete
the domains and certificates** (`--all`), so setting up again brings them back. Your projects are never touched.

## Coming from LocalDock

When devtopd first starts, it brings over LocalDock's domains, projects and environments from
`~/Library/Application Support/LocalDock/localdock.db`, once. LocalDock's own files are left as they were; stop
LocalDock first so the two don't compete, then remove it with `localdock uninstall`.
