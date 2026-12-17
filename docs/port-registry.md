# Port registry

When several projects each want port 3000, things break in confusing ways. Devtop keeps one list of which project owns which port, and uses it to:

- give new projects, and the agents you connect, a port nobody else has (`devtop free`, or `free_port` for an agent),
- warn when a project runs on another project's port, or on a port missing from the list,
- warn when an app whose sign-in redirect is registered for one port runs on another,
- show a live board of every port given out, on **Servers** under **Port registry**.

## The list Devtop keeps

It has two parts:

- **Your projects' ports**, taken from the saved projects. Change a part's port and the list changes with it.
- **Reserved ports**, for everything else: a database, a container, a test server. Add one with **Reserve a Port…**. Mark it **Never move it** when the port is written down somewhere else, such as a sign-in provider's redirect address: then neither Devtop nor an agent changes it until you unlock it.

New ports come from 4100 to 4999 (front ends) and 8100 to 8999 (back ends), away from ports in use and ports macOS keeps (5000 and 7000), or from your own ranges when you bring them from a PORTS.md.

`devtop registry` prints the list (`--json` for scripts). Agents read it with `port_registry` and add to it with `reserve_port` and `release_port`. **Settings › Integrations › Export…** writes it as a PORTS.md to share.

## Coming from a PORTS.md

If you already keep a `PORTS.md`, Devtop reads it as it is and never edits it. To have one list instead of two, choose **Keep in Devtop…** (on Servers, or in Settings › Integrations), or run `devtop registry import PORTS.md`. The ports, ranges and headings come across once; ports under a heading that says frozen, fixed or locked, and sign-in redirect ports, come in locked. After that the file isn't read any more.

## Where Devtop looks

The file chosen in **Settings › Integrations**, otherwise the first of:

1. `~/.config/devtop/PORTS.md`
2. `~/dev/PORTS.md`
3. `~/Developer/PORTS.md`
4. `~/Projects/PORTS.md`

The CLI also accepts `DEVTOP_PORTS=/path/to/PORTS.md`.

## Format

Plain Markdown tables. Headings group ports on the board.

```markdown
# Local dev ports — `~/dev`

Next free: Web **4004** · API **8103**.

## Ranges

| Range | Use |
|---|---|
| 4000–4099 | Web frontends |
| 8100–8199 | APIs and websockets |

## Shared services

| Port | Service |
|---|---|
| 5432 | PostgreSQL |
| 6379 | Redis |

## Apps — frontend ports used by OAuth redirect URIs

| Project | Frontend | Backend |
|---|---|---|
| Storefront (`shop-web`) | 4000 | 8100 |

## Everything else

| Port | Project | Service |
|---|---|---|
| 4001 | blog | Astro |
| 8101 | billing | API |
| 5173+ | Vite | tolerated, not registered |
```

Rules:
- A table needs a `Port` column, or `Frontend` / `Backend` columns. Several ports can share a cell: `8501, 8502`.
- `Project` names the folder that owns the port. Backticked names count too, so `Storefront (`shop-web`)` matches a folder called `shop-web`. Rows without a project are shared services that anyone may use.
- A port ending in `+` (`5173+`) marks a range that tools pick from automatically; it is tolerated rather than owned.
- The first heading's backticked path (`~/dev`) is the folder the registry covers. Ports used by projects inside it but missing from the file are flagged.
- A `Ranges` table and a `Next free:` line feed the "next free" suggestions.
- If a heading mentions OAuth, OIDC, SSO, redirects or an identity provider, the `Frontend` ports under it are treated as sign-in redirect ports.
