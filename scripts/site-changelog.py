#!/usr/bin/env python3
"""Writes changelog.html into the assembled website from CHANGELOG.md. Run by site-release.sh on every deploy.

    scripts/site-changelog.py <site folder> <CHANGELOG.md> [published version ...]

Given the published versions (0.5.9 1.0.0 …), only those are listed, so a version written up but not yet released
isn't shown as out. Without them, every version is listed. Unreleased work is never listed.
"""
import html, re, sys, pathlib
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import sitepage  # noqa: E402

site, source, published = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2]), set(sys.argv[3:])


def inline(t):
    t = html.escape(t, quote=False)
    t = re.sub(r"`([^`]+)`", r"<code>\1</code>", t)
    t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", t)
    t = re.sub(r"\[([^\]]+)\]\((https?://[^)\s]+)\)", r'<a href="\2">\1</a>', t)
    return t


versions, cur = [], None
for line in source.read_text().splitlines():
    if m := re.match(r"## \[([^\]]+)\](?:\s+[–-]\s+(\S+))?", line):
        cur = None if m[1].lower() == "unreleased" or (published and m[1] not in published) else {"v": m[1], "date": m[2] or "", "lines": []}
        if cur: versions.append(cur)
    elif cur is not None and not re.match(r"\[[^\]]+\]:\s", line):
        cur["lines"].append(line)


def body(lines):
    out, depth = [], 0
    def close(to):
        nonlocal depth
        while depth > to: out.append("</li></ul>"); depth -= 1
    for line in lines:
        if not line.strip(): continue
        if m := re.match(r"### (.+)", line):
            close(0); out.append(f"<h3>{inline(m[1])}</h3>")
        elif m := re.match(r"( *)- (.*)", line):
            level = 1 + len(m[1]) // 2
            if level > depth:
                while depth < level: out.append("<ul><li>"); depth += 1
            else:
                close(level); out.append("</li><li>")
            out.append(inline(m[2]))
        elif depth:
            out.append(" " + inline(line.strip()))
        else:
            out.append(f"<p>{inline(line)}</p>")
    close(0)
    return "".join(out)


def nice(d):
    m = re.match(r"(\d{4})-(\d\d)-(\d\d)$", d)
    months = "January February March April May June July August September October November December".split()
    return f"{int(m[3])} {months[int(m[2]) - 1]} {m[1]}" if m else d


sections = "\n".join(
    f'<section id="v{v["v"]}"><h2><a href="#v{v["v"]}">Devtop {v["v"]}</a></h2>'
    f'<p class="when">{nice(v["date"])}</p>{body(v["lines"])}</section>' for v in versions)
page = sitepage.shell("changelog.html", "What’s new in Devtop · Changelog", "Every Devtop release and what changed in it, newest first. Devtop updates itself, so each one reaches you when it is out.",
    f"""<h1>What’s new in Devtop</h1>
<p class="lead">Every release, newest first. Devtop updates itself, so you get each one when it’s out.</p>
{sections}""", main_class="doc rel")
(site / "changelog.html").write_text(page)
print(f"changelog.html lists {len(versions)} versions")
