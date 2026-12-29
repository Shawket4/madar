#!/usr/bin/env python3
"""What's new in a release, from the names of its commits.

    whats_new.py --app tayar [--tag tayar-v1.1.0] [--ref HEAD] [--repo .]
                 [--format md|text]

A release with its own words (apps/<app>/release_notes/<version>.json, the file
the Windows update shows) says those, in English and Arabic, and nothing else.
Without that file it lists the commits since the app's previous release that
touched the app, newest first. md is a section for the GitHub release; text is for TestFlight.

Left out: merges, version bumps, and the names that say they change nothing a
person sees (ci:, chore:, docs:, test:, build:, style:, refactor:). A commit that
opens with another app's name ("Tayar: ...") is not listed for this one, whatever
shared code it touched. So: name a commit for the person who will read it here.
"""
import argparse
import json
import os
import re
import subprocess
import sys

CRATES = "rust-core/crates/"
UI = "packages/design_system"
# app: (tag prefix, what it is made of, the names its commits open with)
APPS = {
    "pos": ("v", ["apps/madar", "packages/app_core", "packages/app_update", "packages/features",
                  "packages/rust_bridge", UI, CRATES + "madar-core", CRATES + "madar-frb",
                  CRATES + "madar-usbprint", CRATES + "madar-updater"],
            ["pos", "till", "the till", "windows till"]),
    "dashboard": ("dash-v", ["apps/dashboard", "packages/app_update", "packages/dashboard_api",
                             "packages/dashboard_core", "packages/dashboard_features",
                             "packages/dashboard_kit", "packages/rust_bridge_dashboard", UI,
                             CRATES + "madar-frb-dashboard"],
                  ["dashboard", "flutter dashboard"]),
    "staff": ("staff-v", ["apps/staff", "packages/staff_core", "packages/rust_bridge_staff", UI,
                          CRATES + "madar-frb-staff"], ["staff", "dawam"]),
    "kitchen": ("kitchen-v", ["apps/kitchen", CRATES + "madar-kitchen-ffi"], ["kitchen"]),
    "tayar": ("tayar-v", ["apps/tayar", "packages/rust_bridge_tayar", UI,
                          CRATES + "madar-frb-tayar", CRATES + "madar-core/src/tayar",
                          CRATES + "madar-core/src/tayar.rs"], ["tayar"]),
    "rescue": ("rescue-v", ["apps/rescue"], ["rescue"]),
}
NAMES = "|".join(sorted((n for a in APPS.values() for n in a[2]), key=len, reverse=True))
OPENS_WITH = re.compile(rf"^({NAMES})(?:'s\b|\s*[:,])", re.I)
QUIET = re.compile(r"^(ci|chore|docs?|tests?|build|style|refactor)(\([^)]*\))?!?:", re.I)
BUMP = re.compile(rf"^(({NAMES}|madar[\s-]\w+)?\s*v?\d+\.\d+\.\d+\b|release\b.*\d+\.\d+\.\d+)", re.I)
KIND = re.compile(r"^(feat|fix|perf)(\([^)]*\))?!?:\s*", re.I)
VERSION = re.compile(r"(\d+)\.(\d+)\.(\d+)(?:-(.+))?$")
MOST = 40
TESTFLIGHT_MOST = 3900  # Apple takes 4000 characters


def git(repo, *args):
    return subprocess.run(["git", "-C", repo, *args], check=True, text=True, capture_output=True).stdout


def key(version):
    """Sorts 1.0.0-beta.2 before 1.0.0, and beta.2 before beta.10."""
    m = VERSION.fullmatch(version)
    if not m:
        return None
    pre = [(0, int(p), "") if p.isdigit() else (1, 0, p) for p in re.split(r"[.-]", m[4])] if m[4] else []
    return (int(m[1]), int(m[2]), int(m[3]), 0 if m[4] else 1, pre)


def previous_tag(repo, prefix, tag, ref):
    """The release before this one. A real release looks past the pre-releases."""
    now = key(tag[len(prefix):]) if tag else None
    here = git(repo, "rev-parse", f"{ref}^{{commit}}").strip()
    found = []
    for line in git(repo, "for-each-ref", "--format=%(refname:short) %(objectname) %(*objectname)",
                    f"refs/tags/{prefix}[0-9]*").splitlines():
        name, *shas = line.split()
        k = key(name[len(prefix):])
        if k is None or name == tag or (tag is None and here in shas):
            continue
        if now and (k >= now or (now[3] == 1 and k[3] == 0)):
            continue
        found.append((k, name))
    return max(found)[1] if found else None


def commit_names(repo, app, since, ref):
    _, paths, mine = APPS[app]
    out, seen = [], set()
    for name in git(repo, "log", "--no-merges", "--format=%s", f"{since}..{ref}", "--", *paths).splitlines():
        name = name.strip()
        other = OPENS_WITH.match(name)
        if not name or QUIET.match(name) or BUMP.match(name):
            continue
        if other and other[1].lower() not in mine:
            continue
        name = re.sub(r"\s*\(#\d+\)$", "", KIND.sub("", name))
        name = name[:1].upper() + name[1:]
        if name.lower() not in seen:
            seen.add(name.lower())
            out.append(name)
    return out


def written(repo, app, version):
    """The words somebody wrote for this version, English then Arabic; or none."""
    folder = {"pos": "madar"}.get(app, app)
    file = os.path.join(repo, "apps", folder, "release_notes", f"{version}.json")
    if not os.path.exists(file):
        return []
    with open(file, encoding="utf-8") as f:
        notes = json.load(f)["notes"]
    return [notes[lang].strip() for lang in ("en", "ar") if (notes.get(lang) or "").strip()]


def escape(name):
    """A commit name is text: it may not mention a person or draw anything."""
    name = re.sub(r"([\\`*_\[\]<>])", r"\\\1", name)
    return name.replace("@", "@\u200b")


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--app", required=True, choices=APPS)
    p.add_argument("--tag")
    p.add_argument("--ref", default="HEAD")
    p.add_argument("--repo", default=".")
    p.add_argument("--format", choices=["md", "text"], default="md")
    a = p.parse_args()

    prefix = APPS[a.app][0]
    tag = a.tag if a.tag and a.tag.startswith(prefix) and key(a.tag[len(prefix):]) else None
    own = written(a.repo, a.app, tag[len(prefix):]) if tag else []
    if own:
        text = "\n\n".join(own) + "\n"
        if a.format == "text":
            sys.stdout.write(text[:TESTFLIGHT_MOST])
        else:
            print(f"## What's new\n\n{text}")
        return
    since = previous_tag(a.repo, prefix, tag, a.ref)
    names = commit_names(a.repo, a.app, since, a.ref) if since else []
    if not since:
        lines = ["The first release."]
    elif not names:
        lines = ["Small fixes and improvements."]
    else:
        lines = names[:MOST]

    if a.format == "text":
        text = ""
        for line in lines:
            line = f"- {line}\n" if names else line + "\n"
            if len(text) + len(line) > TESTFLIGHT_MOST:
                break
            text += line
        sys.stdout.write(text)
        return
    print("## What's new\n")
    for line in lines:
        print(f"- {escape(line)}" if names else line)
    if len(names) > MOST:
        print(f"- and {len(names) - MOST} more")
    repo = os.environ.get("GITHUB_REPOSITORY")
    if since and tag and repo:
        print(f"\n[Every change since {since}](https://github.com/{repo}/compare/{since}...{tag})")
    print()


if __name__ == "__main__":
    main()
