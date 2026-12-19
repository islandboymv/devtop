#!/usr/bin/env python3
"""Turns the repository's documents into pages of the website, and gives every reading page the home page's bar and
footer. Run by site-release.sh on every deploy, after the changelog is written.

    scripts/site-docs.py <site folder> <repository folder>
"""
import html
import pathlib
import re
import sys

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import sitepage  # noqa: E402

site, repo = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])


def doc(source, name, title, description, lang="en", lead=None, until=None):
    text = (repo / source).read_text()
    if until:
        # The rest is for people changing Devtop's code, which lives on GitHub.
        text = text.split(until)[0] + f"Writing a module of your own? [How to add one]({sitepage.GH}/blob/main/{source}#adding-a-module) is with the code on GitHub.\n"
    if source == "README.zh-CN.md":
        # GitHub's centred header: the icon, badges and rule read badly as a page; the site has its own bar.
        text = re.sub(r'</?div[^>]*>|<img src="Resources/icon-256.png"[^>]*>|^---$', "", text, flags=re.M)
        text = re.sub(r"^\[English\]\(README\.md\).*$", "", text, flags=re.M)
    body = sitepage.markdown(text, source)
    if lead:
        body = re.sub(r"(</h1>)", r"\1\n" + f'<p class="lead">{lead}</p>', body, count=1)
    (site / name).write_text(sitepage.shell(name, title, description, body, lang=lang))


doc("docs/install.md", "install.html", "Install Devtop on your Mac: Homebrew or disk image",
    "Install Devtop, the free Mac app for local development, with Homebrew or the disk image, and open it the first time.")
doc("docs/privacy.md", "privacy.html", "Privacy: what Devtop reads, and when it goes online",
    "What Devtop reads on your Mac, what it keeps, and the only times it goes online. No account and no telemetry.")
doc("docs/ROADMAP.md", "roadmap.html", "Devtop roadmap: what comes next",
    "What comes next in Devtop, the free Mac app for local development, and where you can help.")
doc("docs/mcp.md", "mcp.html", "Devtop MCP server: let coding agents run your projects",
    "Connect Claude Code, Codex, Cursor or any MCP client to Devtop, so your agent can start projects, read logs and email, and run tests.")
doc("docs/local-domains.md", "local-domains.html", "Local HTTPS domains on a Mac, like shop.test · Devtop",
    "Give each local project a real address such as https://shop.test instead of localhost:4000, with a trusted certificate.")
doc("docs/port-registry.md", "port-registry.html", "A port registry for local development · Devtop",
    "One list of which project owns which port, so two dev servers never fight over port 3000 again.")
doc("docs/modules.md", "modules.html", "Modules: switch on only what you use · Devtop",
    "Devtop's core is always on. Docker, databases, mail, local domains, Git, agents and more are modules you turn on or off.",
    until="## Adding a module")
doc("README.zh-CN.md", "zh.html", "Devtop：在 Mac 上运行你所有的本地项目", "Devtop 是一个免费、开源的原生 Mac 应用，用于本地开发：一键启动整个项目，提供 HTTPS 本地域名、日志、邮件和数据库，并内置 MCP 服务器供编程代理使用。", lang="zh-Hans")

# Licences: Devtop's own, then the notices for what it includes.
mit = "".join(f"<p>{html.escape(' '.join(par.split()))}</p>" for par in (repo / "LICENSE").read_text().strip().split("\n\n"))
notices = sitepage.markdown((repo / "THIRD_PARTY_NOTICES.md").read_text(), "THIRD_PARTY_NOTICES.md", skip_title=True)
(site / "licences.html").write_text(sitepage.shell(
    "licences.html", "Licences: MIT and the software Devtop includes", "Devtop is free and open source under the MIT licence. Here is that licence, and the licences of the software Devtop includes.",
    f'<h1>Licences</h1>\n<p class="lead">Devtop is free and open source under the MIT licence. It also includes software by others, '
    f'whose licences follow.</p>\n<h2 id="mit">Devtop</h2>\n<div class="lic">{mit}</div>\n'
    f'<h2 id="notices">Software Devtop includes</h2>\n{notices}'))


# Every page but the home page wears the home page's bar and footer.
index = (site / "index.html").read_text()
bar, foot = sitepage.chrome(index)
for page in sitepage.pages_of(site):
    name = sitepage.rel(site, page)
    if name != "index.html" and 'href="guide.css' in page.read_text():
        page.write_text(sitepage.crumbs(sitepage.dress(page.read_text(), bar, foot), name))
# A page for addresses that don't exist. GitHub Pages serves it for any path, so it names its files from the top.
(site / "404.html").write_text(sitepage.dress(sitepage.shell("404.html", "Page not found · Devtop", "This page doesn't exist.",
    '<h1>Nothing here</h1>\n<p class="lead">This page doesn\u2019t exist, or it moved.</p>\n'
    '<p><a href="./">Go to the home page</a>, <a href="changelog.html">see what\u2019s new</a> or '
    '<a href="install.html">install Devtop</a>.</p>'), bar, foot).replace("<head>", '<head>\n<base href="/">', 1))

# Search and share tags on every page, then the sitemap that lists them.
for page in sitepage.pages_of(site):
    if page.name != "icons.html" and not sitepage.moved(page.read_text()):
        page.write_text(sitepage.seo(page.read_text(), sitepage.rel(site, page)))
sitepage.sitemap(site, repo)
sitepage.llms(site)

print("pages: install, privacy, roadmap, mcp, local-domains, port-registry, modules, zh, licences; bar and footer on",
      ", ".join(sitepage.rel(site, p) for p in sitepage.pages_of(site) if p.name != "index.html"))
