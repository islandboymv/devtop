"""The shared parts of the website's reading pages (guides, changelog, docs): the bar, the theme switch, the footer, and a
small Markdown reader for the repository's documents. Used by site-changelog.py and site-docs.py."""
import html
import json
import re

GH = "https://github.com/islandboymv/devtop"
SITE = "https://devtop.islandboy.xyz"

# Repository documents that have a page of their own on the site. Anything else in the repository opens on GitHub.
PAGES = {"docs/install.md": "install.html", "docs/privacy.md": "privacy.html", "docs/ROADMAP.md": "roadmap.html",
         "README.zh-CN.md": "zh.html", "CHANGELOG.md": "changelog.html", "LICENSE": "licences.html",
         "THIRD_PARTY_NOTICES.md": "licences.html#notices", "README.md": "./",
         "docs/mcp.md": "mcp.html", "docs/local-domains.md": "local-domains.html", "docs/port-registry.md": "port-registry.html",
         "docs/modules.md": "modules.html"}

HEAD = ('<script>document.documentElement.classList.add("js");try{const t=localStorage.theme;if(t==="dark"||(!t&&matchMedia("(prefers-color-scheme: dark)").matches))'
        'document.documentElement.dataset.theme="dark"}catch{}</script>')
TAIL = ("<script>(()=>{const r=document.documentElement,t=document.querySelector('.bar .thm');if(!t)return;t.hidden=false;"
        "const s=()=>t.setAttribute('aria-checked',r.dataset.theme==='dark');s();t.onclick=()=>{const d=r.dataset.theme!=='dark';"
        "if(d)r.dataset.theme='dark';else delete r.dataset.theme;try{localStorage.theme=d?'dark':'light'}catch{};s()}})()</script>")


def shell(name, title, description, body, lang="en", main_class="doc"):
    """A whole page: `name` is its file name, `title` the tab title. The bar and footer are filled in by dress()."""
    return f"""<!doctype html>
<html lang="{lang}">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(title)}</title>
<meta name="description" content="{html.escape(description)}">
<link rel="canonical" href="{SITE}/{name}">
<meta property="og:title" content="{html.escape(title)}">
<meta property="og:image" content="{SITE}/og.png">
<link rel="icon" type="image/png" href="{SITE}/images/icon-256.png">
<link rel="stylesheet" href="site.css">
<link rel="stylesheet" href="guide.css">
{HEAD}
</head>
<body class="page">
<!--bar-->
<main class="{main_class}">
{body}
</main>
<!--foot-->
{TAIL}
</body>
</html>
"""


def chrome(index_html):
    """The home page's bar and footer, pointed back at the home page."""
    bar = re.search(r'<nav class="bar".*?</nav>', index_html, re.S)[0]
    bar = re.sub(r'\s*<button type="button" class="(k-b|mn-b)".*?</button>', "", bar, flags=re.S)
    foot = re.search(r'<footer class="wrap">.*?</footer>', index_html, re.S)[0]
    home = lambda t: re.sub(r'href="#top"', 'href="./"', re.sub(r'href="#(?!top)', 'href="./#', t))
    return home(bar), home(foot)


def dress(page, bar, foot):
    """Give a reading page the home page's stylesheet, bar, footer and theme switch. Safe to run again."""
    page = re.sub(r'<!--bar-->|<nav class="bar".*?</nav>|<nav>.*?</nav>', lambda m: bar, page, count=1, flags=re.S)
    page = re.sub(r'<!--foot-->|<footer.*?</footer>', lambda m: foot, page, count=1, flags=re.S)
    if 'href="site.css"' not in page:
        page = page.replace('<link rel="stylesheet" href="guide.css">', '<link rel="stylesheet" href="site.css">\n<link rel="stylesheet" href="guide.css">')
    # One theme script, the current one, whatever an older page carried.
    page = re.sub(r'<script>(?:document\.documentElement\.classList\.add\("js"\);)?try\{(?:if\(localStorage|const t=localStorage).*?</script>\n?', "", page, flags=re.S)
    page = page.replace("</head>", HEAD + "\n</head>", 1)
    page = re.sub(r"<script>(?:document\.querySelector\('\.thm'\)|\(\(\)=>\{const r=document\.documentElement,t=).*?</script>", "", page, flags=re.S)
    page = page.replace("</body>", TAIL + "\n</body>", 1)
    page = re.sub(r"<body(?: class=\"[^\"]*\")?>", '<body class="page">', page, count=1)
    page = re.sub(r"<main(?: class=\"([^\"]*)\")?>", lambda m: f'<main class="doc{(" " + m[1].replace("doc", "").replace("log", "rel").strip()) if m[1] and m[1].replace("doc", "").strip() else ""}">', page, count=1)
    return page


def href(target, here):
    """Where a link in the document at `here` (a repository path) should go on the site."""
    if re.match(r"[a-z]+:|#", target):
        return target
    path, _, anchor = target.partition("#")
    base = here.rsplit("/", 1)[0] if "/" in here else ""
    parts = []
    for p in (base + "/" + path if base else path).split("/"):
        if p == "..":
            parts and parts.pop()
        elif p and p != ".":
            parts.append(p)
    full = "/".join(parts)
    if full in PAGES and not (full == "README.md" and anchor):
        page = PAGES[full]
        return page + ("#" + anchor if anchor and "#" not in page else "")
    if full.startswith("docs/images/") or full == "Resources/icon-256.png":
        return "images/" + full.rsplit("/", 1)[1]
    if full.startswith("site/"):
        return full.removeprefix("site/")
    return f"{GH}/blob/main/{full}" + ("#" + anchor if anchor else "")


def slug(text):
    return re.sub(r"[^\w]+", "-", re.sub(r"<[^>]+>", "", text).lower()).strip("-")


def inline(t, here):
    codes = []
    t = re.sub(r"`([^`]+)`", lambda m: codes.append(m[1]) or f"\0{len(codes) - 1}\0", t)
    t = html.escape(t, quote=False)
    t = re.sub(r"!\[([^\]]*)\]\(([^)\s]+)\)", lambda m: f'<img src="{href(m[2], here)}" alt="{m[1]}" width="1600" height="1050" loading="lazy">', t)
    t = re.sub(r"\[([^\]]+)\]\(([^)\s]+)\)", lambda m: f'<a href="{href(m[2], here)}">{m[1]}</a>', t)
    t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", t)
    t = re.sub(r"(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])", r"<em>\1</em>", t)
    return re.sub(r"\0(\d+)\0", lambda m: f"<code>{html.escape(codes[int(m[1])])}</code>", t)


def raw_html(block, here):
    """HTML written into a Markdown file, with its image and link paths pointed at the site."""
    return re.sub(r'(src|href)="([^"]+)"', lambda m: f'{m[1]}="{href(m[2], here)}"', block)


def markdown(text, here, skip_title=False):
    """Headings, paragraphs, lists, code, tables, quotes and inline HTML: what the repository's documents use."""
    lines, out, i = text.splitlines(), [], 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
        elif line.startswith("```"):
            j = i + 1
            while j < len(lines) and not lines[j].startswith("```"):
                j += 1
            out.append('<pre tabindex="0"><code>' + html.escape("\n".join(lines[i + 1:j])) + "</code></pre>")
            i = j + 1
        elif m := re.match(r"(#{1,6}) (.+)", line):
            level, title = len(m[1]), inline(m[2], here)
            if not (skip_title and level == 1 and not any(o.startswith("<h") for o in out)):
                level = max(level, 2) if skip_title else level
                out.append(f'<h{level} id="{slug(title)}">{title}</h{level}>')
            i += 1
        elif line.startswith("|"):
            rows = []
            while i < len(lines) and lines[i].startswith("|"):
                rows.append([c.strip() for c in lines[i].strip().strip("|").split("|")])
                i += 1
            head, body = rows[0], [r for r in rows[1:] if not all(re.fullmatch(r":?-+:?", c) for c in r)]
            out.append('<div class="tbl"><table><thead><tr>' + "".join(f"<th>{inline(c, here)}</th>" for c in head) + "</tr></thead><tbody>"
                       + "".join("<tr>" + "".join(f"<td>{inline(c, here)}</td>" for c in r) + "</tr>" for r in body) + "</tbody></table></div>")
        elif line.startswith(">"):
            quote = []
            while i < len(lines) and lines[i].startswith(">"):
                quote.append(lines[i].lstrip("> "))
                i += 1
            out.append('<p class="note">' + inline(" ".join(quote), here) + "</p>")
        elif line.startswith("<"):
            block = []
            while i < len(lines) and lines[i].strip():
                block.append(lines[i])
                i += 1
            out.append(raw_html("\n".join(block), here))
        elif re.match(r"\s*([-*]|\d+\.) ", line):
            html_list, stack = [], []
            while i < len(lines) and (re.match(r"\s*([-*]|\d+\.) ", lines[i]) or (lines[i].startswith("  ") and lines[i].strip())):
                m = re.match(r"(\s*)([-*]|\d+\.) (.*)", lines[i])
                if not m:
                    html_list.append(" " + inline(lines[i].strip(), here))
                    i += 1
                    continue
                depth, tag = len(m[1]) // 2, "ol" if m[2][0].isdigit() else "ul"
                while len(stack) > depth + 1:
                    html_list.append(f"</li></{stack.pop()}>")
                if len(stack) == depth + 1:
                    html_list.append("</li><li>")
                else:
                    stack.append(tag)
                    html_list.append(f"<{tag}><li>")
                # A task list item ("[ ] To do", "[x] Done") gets a box, not the brackets.
                item = m[3]
                if t := re.match(r"\[([ xX])\] (.*)", item):
                    box = '<span class="box' + (' on' if t[1] != " " else "") + '" aria-hidden="true"></span>'
                    state = "Done: " if t[1] != " " else "To do: "
                    item_html = box + f'<span class="vh">{state}</span>' + inline(t[2], here)
                else:
                    item_html = inline(item, here)
                html_list.append(item_html)
                i += 1
            while stack:
                html_list.append(f"</li></{stack.pop()}>")
            out.append("".join(html_list))
        else:
            para = []
            while i < len(lines) and lines[i].strip() and not re.match(r"(#{1,6} |```|\||>|<|\s*([-*]|\d+\.) )", lines[i]):
                para.append(lines[i].strip())
                i += 1
            if all(re.fullmatch(r"\[!\[.*", p) or p.startswith("![") and "shields.io" in p for p in para):
                continue  # badges
            out.append("<p>" + inline(" ".join(para), here) + "</p>")
    return "\n".join(out)


# Search and sharing ----------------------------------------------------------------------------------------------------

AUTHOR = {"@type": "Person", "name": "IslandBoyMv", "url": "https://github.com/islandboymv"}
# The share picture's description, for people who can't see it.
OG_ALT = {"index.html": "Press Start. Devtop's Projects window, with its sample projects running."}
TAGS = re.compile(r'\s*<(?:meta (?:property="og:[^"]*"|name="(?:twitter:[^"]*|robots|theme-color|color-scheme|author)")'
                  r'|link rel="(?:icon|apple-touch-icon|manifest|canonical|sitemap|alternate" hreflang="[^"]*)")[^>]*>')


def url(name):
    """A page's address. Guides have clean ones: /guides/ and /guides/port-already-in-use."""
    if name == "index.html":
        return f"{SITE}/"
    if name.startswith("guides/"):
        return f"{SITE}/{name.removesuffix('.html').removesuffix('index')}"
    return f"{SITE}/{name}"


def moved(page):
    """A page left at an old address that sends visitors to the new one."""
    return 'http-equiv="refresh"' in page


GUIDES = ["guides/https-test-domains.html", "guides/laravel-and-nextjs.html", "guides/catch-email-locally.html",
          "guides/claude-code-dev-servers.html", "guides/port-already-in-use.html", "guides/stop-leftover-dev-servers.html",
          "guides/which-project-is-this-process.html", "guides/laravel-queue-work-vs-listen.html",
          "guides/laravel-herd-alternative.html", "guides/laravel-valet-alternative.html", "guides/mamp-alternative-mac.html",
          "guides/mailpit-alternative-mac.html", "guides/run-with-devtop-button.html"]


def crumbs(page, name):
    """The trail back at the top of a guide: Devtop › Guides. Safe to run again."""
    if 'class="crumbs"' in page or not name.startswith("guides/"):
        return page
    here = name == "guides/index.html"
    trail = '<a href="./">Devtop</a><span aria-hidden="true">›</span>' + (
        '<span aria-current="page">Guides</span>' if here else '<a href="guides/">Guides</a>')
    return re.sub(r"(<main[^>]*>\n?)", lambda m: m[1] + f'<nav class="crumbs" aria-label="Breadcrumb">{trail}</nav>\n', page, count=1)


def seo(page, name, ld=True):
    """Every page's search and share tags, written the same way from its title and description. Safe to run again."""
    title = html.unescape(re.search(r"<title>(.*?)</title>", page, re.S)[1])
    desc = html.unescape(re.search(r'<meta name="description" content="([^"]*)"', page)[1])
    lang = re.search(r'<html lang="([^"]+)"', page)[1]
    short = re.sub(r"\s+·\s+Devtop$", "", title)
    stem = name.removesuffix(".html")
    image = f"{SITE}/og.png" if name == "index.html" else f"{SITE}/og/{stem}.png"
    alt = OG_ALT.get(name, f"“{short}” beside Devtop's Projects window")
    found = name == "404.html"
    # A page that only hands something on (run.html opens Devtop) says noindex itself, and keeps it on every run.
    hidden = found or bool(re.search(r'<meta name="robots" content="noindex', page))
    e = lambda s: html.escape(s, quote=True)
    tags = [
        f'<link rel="canonical" href="{url(name)}">' if not found else "",
        f'<meta name="robots" content="{"noindex" if hidden else "index, follow, max-image-preview:large, max-snippet:-1"}">',
        '<meta name="color-scheme" content="light dark">',
        '<meta name="theme-color" content="#f4f6fb" media="(prefers-color-scheme: light)">',
        '<meta name="theme-color" content="#0c0d12" media="(prefers-color-scheme: dark)">',
        '<meta name="author" content="IslandBoyMv">',
        '<link rel="icon" href="/favicon.ico" sizes="32x32">',
        '<link rel="icon" type="image/png" href="/icon-192.png" sizes="192x192">',
        '<link rel="apple-touch-icon" href="/apple-touch-icon.png">',
        '<link rel="manifest" href="/site.webmanifest">',
    ]
    if name in ("index.html", "zh.html"):
        tags += [f'<link rel="alternate" hreflang="en" href="{url("index.html")}">',
                 f'<link rel="alternate" hreflang="zh-Hans" href="{url("zh.html")}">',
                 f'<link rel="alternate" hreflang="x-default" href="{url("index.html")}">']
    if not found:
        tags += [
            f'<meta property="og:type" content="{"website" if name == "index.html" else "article"}">',
            '<meta property="og:site_name" content="Devtop">',
            f'<meta property="og:locale" content="{"zh_CN" if lang.startswith("zh") else "en_US"}">',
            f'<meta property="og:url" content="{url(name)}">',
            f'<meta property="og:title" content="{e(OG_TITLE.get(name, short))}">',
            f'<meta property="og:description" content="{e(OG_DESC.get(name, desc))}">',
            f'<meta property="og:image" content="{image}">',
            '<meta property="og:image:type" content="image/png">',
            '<meta property="og:image:width" content="1200">',
            '<meta property="og:image:height" content="630">',
            f'<meta property="og:image:alt" content="{e(alt)}">',
            '<meta name="twitter:card" content="summary_large_image">',
            f'<meta name="twitter:title" content="{e(OG_TITLE.get(name, short))}">',
            f'<meta name="twitter:description" content="{e(OG_DESC.get(name, desc))}">',
            f'<meta name="twitter:image" content="{image}">',
            f'<meta name="twitter:image:alt" content="{e(alt)}">',
        ]
    block = "\n".join(t for t in tags if t)
    page = TAGS.sub("", page)
    page = re.sub(r'(<meta name="description" content="[^"]*">)', lambda m: m[1] + "\n" + block, page, count=1)
    if ld and not found and name != "index.html" and "application/ld+json" not in page:
        data = {"@context": "https://schema.org", "@graph": [
            {"@type": "WebPage" if name in ("changelog.html", "licences.html", "legal.html") else "TechArticle", "headline": short[:110], "description": desc, "url": url(name), "image": image,
             "inLanguage": "zh-Hans" if lang.startswith("zh") else "en", "author": AUTHOR, "publisher": AUTHOR,
             "isPartOf": {"@type": "WebSite", "name": "Devtop", "url": f"{SITE}/"},
             "about": {"@type": "SoftwareApplication", "name": "Devtop", "url": f"{SITE}/",
                       "applicationCategory": "DeveloperApplication", "operatingSystem": "macOS 14 or later"}},
            {"@type": "BreadcrumbList", "itemListElement": [
                {"@type": "ListItem", "position": 1, "name": "Devtop", "item": f"{SITE}/"},
                *([{"@type": "ListItem", "position": 2, "name": "Guides", "item": url("guides/index.html")}] if name in GUIDES else []),
                {"@type": "ListItem", "position": 3 if name in GUIDES else 2, "name": short, "item": url(name)}]}]}
        script = '<script type="application/ld+json">' + json.dumps(data, ensure_ascii=False).replace("</", "<\\/") + "</script>"
        page = page.replace("</head>", script + "\n</head>", 1)
    return page


# What a shared link says, where it should differ from the page's own title and description.
OG_TITLE = {"index.html": "Devtop: press Start, and your whole project runs"}
OG_DESC = {"index.html": "A free Mac app that runs your local projects, with HTTPS addresses, logs, email and databases "
                         "in one place, and an MCP server so your coding agent can do the same."}


# The pages a sitemap lists first, in this order; any other page follows by name.
ORDER = ["index.html", "install.html", "mcp.html", "local-domains.html", "port-registry.html", "modules.html",
         "guides/index.html", *GUIDES, "changelog.html", "roadmap.html", "privacy.html", "zh.html", "licences.html", "legal.html"]


def listed(site):
    """The pages search engines should know about: not the 404 page, previews, or anything marked noindex."""
    pages = [p for p in pages_of(site) if rel(site, p) not in ("404.html", "icons.html")
             and 'name="robots" content="noindex' not in p.read_text()]
    return sorted(pages, key=lambda p: (ORDER.index(rel(site, p)) if rel(site, p) in ORDER else len(ORDER), rel(site, p)))


def pages_of(site):
    """Every page of the site: the top folder and guides/."""
    return sorted(site.glob("*.html")) + sorted(site.glob("guides/*.html"))


def rel(site, p):
    return p.relative_to(site).as_posix()


def changed(repo, name):
    """When a page's words last changed, from the git history of what it is made from."""
    import subprocess
    sources = {"changelog.html": ["CHANGELOG.md"], "licences.html": ["LICENSE", "THIRD_PARTY_NOTICES.md"]}.get(name)
    sources = sources or [src for src, page in PAGES.items() if page == name] or [f"site/{name}"]
    out = subprocess.run(["git", "-C", str(repo), "log", "-1", "--format=%cs", "--", *sources], capture_output=True, text=True)
    return out.stdout.strip() or None


def sitemap(site, repo):
    rows = []
    for p in listed(site):
        name = rel(site, p)
        when = changed(repo, name)
        alt = ""
        if name in ("index.html", "zh.html"):
            alt = "".join(f'\n    <xhtml:link rel="alternate" hreflang="{lang}" href="{url(page)}"/>'
                          for lang, page in (("en", "index.html"), ("zh-Hans", "zh.html"), ("x-default", "index.html")))
        image = f"{SITE}/og.png" if name == "index.html" else f"{SITE}/og/{name.removesuffix('.html')}.png"
        rows.append(f"  <url>\n    <loc>{url(name)}</loc>" + (f"\n    <lastmod>{when}</lastmod>" if when else "") + alt +
                    f"\n    <image:image><image:loc>{image}</image:loc></image:image>\n  </url>")
    (site / "sitemap.xml").write_text(
        '<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" '
        'xmlns:xhtml="http://www.w3.org/1999/xhtml" xmlns:image="http://www.google.com/schemas/sitemap-image/1.1">\n'
        + "\n".join(rows) + "\n</urlset>\n")


def llms(site):
    """llms.txt (llmstxt.org): what Devtop is and where each page is, in plain Markdown for answer engines."""
    def meta(p):
        t = p.read_text()
        title = html.unescape(re.search(r"<title>(.*?)</title>", t, re.S)[1])
        return re.sub(r"\s+·\s+Devtop$", "", title), html.unescape(re.search(r'<meta name="description" content="([^"]*)"', t)[1])
    groups = {"Guides": ["install.html", "mcp.html", "local-domains.html", "port-registry.html", "modules.html"],
              "Guides to local development on a Mac": GUIDES,
              "Optional": ["changelog.html", "roadmap.html", "privacy.html", "zh.html", "licences.html", "legal.html"]}
    out = ["# Devtop", "",
           "> " + meta(site / "index.html")[1], "",
           "Devtop is a free, open source (MIT) native macOS app for local development, for macOS 14 or later. "
           "It starts each project's parts together (web, API, queue, database), gives them HTTPS addresses such as "
           "https://shop.test, catches the email they send, and shows their logs, tests, git status and CI runs. "
           "A built-in MCP server lets coding agents such as Claude Code, Codex, Cursor and Gemini CLI do the same. "
           "Install it with Homebrew (`brew tap islandboymv/tap`, `brew trust islandboymv/tap`, then `brew install --cask devtop`) or the disk image from GitHub Releases. "
           "There is no account and no telemetry.", "",
           f"- [Website]({SITE}/)", f"- [Source code]({GH})", f"- [Download]({GH}/releases/latest)", ""]
    for heading, names in groups.items():
        out += [f"## {heading}", ""]
        for n in names:
            if (site / n).exists():
                t, d = meta(site / n)
                out.append(f"- [{t}]({url(n)}): {d}")
        out.append("")
    (site / "llms.txt").write_text("\n".join(out))
