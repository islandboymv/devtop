# Port registry

When several projects each want port 3000, things break in confusing ways. A port registry is a Markdown file that says which project owns which port. Devtop reads it to:

- warn when a project runs on another project's port, or on a port missing from the file,
- warn when an app whose sign-in redirect is registered for one port runs on another,
- show a live board of every registered port (the **Port registry** module),
- suggest ports for new stacks, and find the next free port (`devtop free`).

Devtop only reads the file; it never edits it.

## Without a PORTS.md

You don't need one. Without a file, Devtop keeps the list from your saved projects: each part's port, under the project's name. New projects get free ports from 4100 to 4999 (front ends) and 8100 to 8999 (back ends), away from ports in use, ports other projects own and ports macOS keeps (5000 and 7000). **Settings › Port Registry › Export…** writes the list as a PORTS.md, if you want one to share or edit.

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
