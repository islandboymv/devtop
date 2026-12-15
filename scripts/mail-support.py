#!/usr/bin/env python3
"""Boils caniemail.com's data.json down to Sources/Engine/MailSupportData.swift, which the Mail check reads.

    curl -fLo /tmp/caniemail.json https://www.caniemail.com/api/data.json
    python3 -I scripts/mail-support.py /tmp/caniemail.json

One line per feature: its slug, its name, and one letter per mail app for the newest version tested:
y supported, a partly, n not, - unknown. The data is MIT licensed (see THIRD_PARTY_NOTICES.md).
"""
import json, os, re, sys

data = json.load(open(sys.argv[1], encoding="utf-8"))
features = data["data"]
counts = {}
for f in features:
    for family, platforms in f["stats"].items():
        for platform in platforms:
            counts[(family, platform)] = counts.get((family, platform), 0) + 1
# Mail apps tested for only a handful of features would say nothing about most emails.
clients = [c for c, n in counts.items() if n >= len(features) / 2]
families = data["nicenames"]["family"]

def letter(feature, family, platform):
    versions = list(feature["stats"].get(family, {}).get(platform, {}).values())  # oldest first
    code = versions[-1].split()[0] if versions else "u"
    return code if code in "yan" else "-"

def safe(s):
    s = re.sub(r"\s+", " ", s).strip()
    assert "|" not in s and '"""' not in s and "\\" not in s, s
    return s

out = ["// Made by scripts/mail-support.py from https://www.caniemail.com/api/data.json. Don't edit it by hand.",
       "// Copyright (c) 2019 Rémi Parmentier, MIT licence: see THIRD_PARTY_NOTICES.md.", "",
       "extension MailSupport {", f'    public static let updated = "{data["last_update_date"][:10]}"',
       "    /// family|platform|name, in the order of the letters below.", '    static let clientTable = """']
out += [f"    {a}|{b}|{safe(families[a])}" for a, b in clients]
out += ['    """', "    /// slug|name|support", '    static let featureTable = """']
for f in sorted(features, key=lambda f: f["slug"]):
    assert re.fullmatch(r"[a-z0-9-]+", f["slug"])
    out.append(f'    {f["slug"]}|{safe(f["title"])}|{"".join(letter(f, *c) for c in clients)}')
out += ['    """', "}", ""]
path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "Sources", "Engine", "MailSupportData.swift")
open(path, "w", encoding="utf-8").write("\n".join(out))
print(f"{len(features)} features, {len(clients)} mail apps")
