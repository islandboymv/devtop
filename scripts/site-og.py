#!/usr/bin/env python3
"""Makes the website's share pictures (what a link shows in Messages, Slack, X, LinkedIn…) and its icons.

    python3 scripts/site-og.py

Run it on a Mac with Google Chrome when a page is added or a title changes, and commit what it writes:
site/og.png (the home page), site/og/<page>.png (every other page), and the icons in site/.
The site build doesn't run it, because the build machine has no browser."""
import base64
import html
import pathlib
import subprocess
import sys
import tempfile

from PIL import Image, ImageFilter

REPO = pathlib.Path(__file__).resolve().parent.parent
SITE = REPO / "site"
SHOTS = REPO / "docs" / "images"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
ICON_SRC = REPO / "Resources" / "icon-1024.png"

# page: (title, line under it, screenshot from docs/images or None)
PAGES = {
    "changelog": ("What’s new in Devtop", "Every release, newest first.", "overview-dark.png"),
    "install": ("Install Devtop", "With Homebrew or the disk image, in about a minute.", "projects.png"),
    "privacy": ("Privacy", "What Devtop reads on your Mac, and when it goes online.", "processes.png"),
    "roadmap": ("Roadmap", "What comes next, and where you can help.", "history.png"),
    "mcp": ("Devtop for coding agents", "A built-in MCP server: agents start your projects, read the logs and run the tests.", "agents.png"),
    "local-domains": ("Local domains with HTTPS", "https://shop.test instead of localhost:4000.", "domains.png"),
    "port-registry": ("One list of ports", "So two projects never want the same one.", "servers.png"),
    "modules": ("Modules", "Switch on only the parts of Devtop you use.", "services.png"),
    "zh": ("Devtop", "按下 Start，整个项目就跑起来。", "projects.png"),
    "licences": ("Licences", "MIT, and the software Devtop includes.", None),
    "legal": ("Copyright and trademarks", "What you may do with Devtop, and whose names appear on the site.", None),
    "guides/index": ("Guides", "Fixes for local development on a Mac.", "servers.png"),
    "guides/https-test-domains": ("Local HTTPS .test domains", "https://shop.test instead of localhost:3000, on your Mac.", "domains.png"),
    "guides/laravel-and-nextjs": ("Laravel and Next.js, together", "Fixed ports, one command, and Sanctum cookies that work.", "project.png"),
    "guides/catch-email-locally": ("Catch the emails your app sends", "Every email kept on your Mac, none sent to real inboxes.", "mail.png"),
    "guides/claude-code-dev-servers": ("Let Claude Code run your dev servers", "Fixed ports, readable logs, and tools through MCP.", "agents.png"),
    "guides/port-already-in-use": ("“Port 3000 is already in use”", "Find what holds a port on your Mac and stop it safely.", "servers.png"),
    "guides/stop-leftover-dev-servers": ("Stop the dev servers you forgot", "Every server still running on your Mac, and how to stop it.", "processes.png"),
    "guides/laravel-queue-work-vs-listen": ("queue:work or queue:listen?", "Why your Laravel worker runs old code, and how to fix it.", "project.png"),
    "guides/laravel-herd-alternative": ("A Laravel Herd alternative", "For Mac projects that aren't only PHP: Next.js, Rails, Django, Go.", "project.png"),
    "guides/laravel-valet-alternative": ("A Laravel Valet alternative", "When a site is more than PHP: workers, front ends, mail.", "domains.png"),
    "guides/mamp-alternative-mac": ("A MAMP alternative", "For framework dev servers, PostgreSQL and mixed stacks.", "services.png"),
    "guides/mailpit-alternative-mac": ("Mailpit or Devtop?", "Catching local email on a Mac, and which to pick.", "mail.png"),
    "guides/run-with-devtop-button": ("A Run with Devtop button", "Clone your repository into Devtop from its README.", "projects.png"),
    "run": ("Open in Devtop", "Devtop asks before it clones anything.", "projects.png"),
    "guides/which-project-is-this-process": ("Which project is this process?", "Find the project behind a “node” or “php” process on your Mac.", "processes.png"),
}

BASE = """<!doctype html><meta charset="utf-8"><style>
*{margin:0;box-sizing:border-box}
body{width:1200px;height:630px;overflow:hidden;position:relative;color:#fff;font-family:system-ui,-apple-system,"PingFang SC",sans-serif;
 background:radial-gradient(900px 520px at 78% 118%,#2b4bd855,transparent 70%),radial-gradient(700px 400px at 0% -10%,#7a5cff22,transparent 70%),#0c0d12}
.brand{position:absolute;left:60px;top:52px;display:flex;align-items:center;gap:18px;font:700 34px system-ui}
.brand img{width:76px;height:76px}
.tag{position:absolute;right:64px;top:74px;font-size:25px;color:#aeb5c4}
h1,p{text-wrap:balance}
h1{font-weight:760;font-stretch:125%;letter-spacing:-.04em;line-height:1}
.shot{position:absolute;border-radius:16px;box-shadow:0 0 0 1px #ffffff26,0 40px 90px #0009}
</style>"""


def data(path):
    return "data:image/png;base64," + base64.b64encode(path.read_bytes()).decode()


def render(markup, out):
    with tempfile.TemporaryDirectory() as tmp:
        page = pathlib.Path(tmp) / "og.html"
        page.write_text(markup)
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars", "--force-device-scale-factor=1",
                        "--window-size=1200,630", f"--screenshot={out}", page.as_uri()], check=True, capture_output=True)
    Image.open(out).convert("RGB").save(out, optimize=True)


def home(icon):
    return BASE + f"""<body>
<div class="brand"><img src="{icon}">Devtop</div><div class="tag">Free and open source for Mac</div>
<h1 style="position:absolute;left:0;right:0;top:150px;text-align:center;font-size:138px">Press Start.</h1>
<p style="position:absolute;left:0;right:0;top:308px;text-align:center;font-size:29px;color:#c9cfdb">Your whole project runs: servers, HTTPS addresses, logs, email and databases.</p>
<img class="shot" src="{data(SHOTS / 'projects.png')}" style="left:100px;top:376px;width:1000px">
</body>"""


def card(icon, title, line, shot):
    size = 84 if len(title) <= 18 else 70 if len(title) <= 30 else 60
    pic = (f'<img class="shot" src="{data(SHOTS / shot)}" style="left:740px;top:170px;width:820px">' if shot else
           f'<img src="{icon}" style="position:absolute;right:70px;top:150px;width:330px;filter:drop-shadow(0 30px 60px #0008)">')
    width = 640 if shot else 700
    return BASE + f"""<body>
<div class="brand"><img src="{icon}">Devtop</div>
{pic}
<div style="position:absolute;left:60px;top:200px;width:{width}px">
<h1 style="font-size:{size}px">{html.escape(title)}</h1>
<p style="margin-top:28px;font-size:30px;line-height:1.35;color:#c9cfdb">{html.escape(line)}</p>
</div>
<div style="position:absolute;left:60px;bottom:52px;font-size:24px;color:#8f97a8">devtop.islandboy.xyz</div>
</body>"""


def icons():
    """favicon.ico, apple-touch-icon.png and the web app icons, from the app icon."""
    src = Image.open(ICON_SRC).convert("RGBA")
    # The app icon has a transparent margin around its rounded square. Phones round the corners themselves,
    # so their icons are the square alone, with the corners filled in its own colour.
    box = src.getchannel("A").point(lambda a: 255 if a > 200 else 0).getbbox()
    # Inset a little so the rounded square's lighter rim doesn't show in the corners.
    inset = round((box[2] - box[0]) * .03)
    square = src.crop((box[0] + inset, box[1] + inset, box[2] - inset, box[3] - inset))
    # The square shades from top to bottom: fill each row of the corners with that row's colour.
    top, bottom = square.getpixel((square.width // 2, 6)), square.getpixel((square.width // 2, square.height - 7))
    solid = Image.new("RGBA", square.size)
    for y in range(square.height):
        f = y / (square.height - 1)
        solid.paste(tuple(round(a + (b - a) * f) for a, b in zip(top, bottom)), (0, y, square.width, y + 1))
    # Only the inside of the rounded square, without its lighter rim, goes on top.
    inside = src.getchannel("A").point(lambda a: 255 if a > 250 else 0).filter(ImageFilter.MinFilter(41))
    inside = inside.crop((box[0] + inset, box[1] + inset, box[2] - inset, box[3] - inset)).filter(ImageFilter.GaussianBlur(2))
    solid.paste(square, (0, 0), inside)
    solid = solid.convert("RGB")
    solid.resize((180, 180), Image.LANCZOS).save(SITE / "apple-touch-icon.png", optimize=True)
    solid.resize((512, 512), Image.LANCZOS).save(SITE / "icon-512.png", optimize=True)
    solid.resize((192, 192), Image.LANCZOS).save(SITE / "icon-192.png", optimize=True)
    # Tabs show the icon as it is in the Dock, margin and all, which reads best at 16 and 32 pixels.
    tight = src.crop((box[0] - 8, box[1] - 8, box[2] + 8, box[3] + 8))
    tight.save(SITE / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)])
    tight.resize((256, 256), Image.LANCZOS).save(SITE / "icon.png", optimize=True)


def main():
    if not ICON_SRC.exists():
        sys.exit(f"Missing {ICON_SRC}")
    icons()
    icon = data(SITE / "icon.png")
    (SITE / "og" / "guides").mkdir(parents=True, exist_ok=True)
    render(home(icon), SITE / "og.png")
    for name, (title, line, shot) in PAGES.items():
        render(card(icon, title, line, shot), SITE / "og" / f"{name}.png")
    print("share pictures:", 1 + len(PAGES), "and icons written to site/")


main()
