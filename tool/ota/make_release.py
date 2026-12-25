#!/usr/bin/env python3
"""Write and sign the release.json of one Windows build (Windows OTA).

    python3 tool/ota/make_release.py --app pos \
        --zip artifacts/windows-build/MadarPOS-Windows.zip \
        --name Madar-POS-0.22.0-windows.zip --folder 0.22.0 --tag v0.22.0 \
        --build 512 --pubspec apps/madar/pubspec.yaml \
        --notes-dir apps/madar/release_notes --key-file key.pem --out ota/ \
        [--check-pubkey rust-core/crates/madar-core/src/updates.rs]

Writes <out>/<name>.release.json (the exact bytes that are signed) and
<out>/<name>.release.json.sig (the ed25519 signature, hex). The box copies
both, unchanged, into /updates/<app>/windows/{stable,beta,history}.json; the
apps check the signature with the public key in madar-core (updates.rs)
before believing a byte of it.

Exit 2: the build cannot be published as an update (tag and pubspec
disagree, the key does not match the apps' public key). Only stdlib + the
openssl CLI (3.x: `pkeyutl -rawin`).
"""
import argparse, datetime, hashlib, json, os, re, subprocess, sys, tempfile

BASE = "https://downloads.madar-pos.cloud"


def fail(msg):
    print(f"::error::{msg}")
    sys.exit(2)


def pubspec_version(path):
    m = re.search(r"^version:\s*([0-9]+\.[0-9]+\.[0-9]+)", open(path, encoding="utf-8").read(), re.M)
    if not m:
        fail(f"no version in {path}")
    return m.group(1)


def app_public_key(updates_rs):
    """The UPDATE_PUBLIC_KEY bytes from madar-core/src/updates.rs, as hex."""
    src = open(updates_rs, encoding="utf-8").read()
    m = re.search(r"UPDATE_PUBLIC_KEY: \[u8; 32\] = \[(.*?)\];", src, re.S)
    if not m:
        fail(f"no UPDATE_PUBLIC_KEY in {updates_rs}")
    return "".join("%02x" % int(b, 16) for b in re.findall(r"0x([0-9a-fA-F]{2})", m.group(1)))


def key_public_hex(key_file):
    der = subprocess.run(["openssl", "pkey", "-in", key_file, "-pubout", "-outform", "DER"],
                         check=True, capture_output=True).stdout
    return der[-32:].hex()


def sign(key_file, data):
    with tempfile.TemporaryDirectory() as d:
        msg, sig = os.path.join(d, "msg"), os.path.join(d, "sig")
        open(msg, "wb").write(data)
        subprocess.run(["openssl", "pkeyutl", "-sign", "-inkey", key_file, "-rawin", "-in", msg, "-out", sig],
                       check=True, capture_output=True)
        return open(sig, "rb").read().hex()


def main():
    ap = argparse.ArgumentParser()
    for a in ["--app", "--zip", "--name", "--folder", "--tag", "--build", "--pubspec", "--notes-dir",
              "--key-file", "--out"]:
        ap.add_argument(a, required=True)
    ap.add_argument("--check-pubkey", help="updates.rs: refuse a key the apps would not trust")
    ap.add_argument("--commit-notes", help="What's new from the commit names, for a version with no notes file")
    ap.add_argument("--base", default=BASE)
    a = ap.parse_args()

    version = pubspec_version(a.pubspec)
    folder_core = a.folder.split("-", 1)[0]
    if folder_core != version:
        fail(f"tag {a.tag} (folder {a.folder}) is not pubspec version {version}: bump pubspec or fix the tag")
    if a.check_pubkey:
        want, got = app_public_key(a.check_pubkey), key_public_hex(a.key_file)
        if want != got:
            fail("UPDATE_SIGNING_KEY does not match UPDATE_PUBLIC_KEY in madar-core: the apps would refuse every update")

    notes_file = os.path.join(a.notes_dir, f"{version}.json")
    notes = {}
    if os.path.exists(notes_file):
        notes = json.load(open(notes_file, encoding="utf-8"))
    elif a.commit_notes:
        # Commit names are English: an Arabic till says only that there are fixes.
        notes = {"notes": {"en": open(a.commit_notes, encoding="utf-8").read().strip(), "ar": "إصلاحات وتحسينات."}}
        print(f"::notice::{notes_file} is missing: the update says What's new from the commit names")
    else:
        print(f"::warning::{notes_file} is missing: the update goes out with no release notes")

    data = open(a.zip, "rb").read()
    min_supported = notes.get("min_supported_version") or None
    if min_supported is not None and not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", str(min_supported)):
        fail(f"{notes_file}: min_supported_version {min_supported!r} is not a.b.c")
    release = {
        "schema": 1,
        "app": a.app,
        "platform": "windows",
        "version": version,
        "build": int(a.build),
        "tag": a.tag,
        "prerelease": "-" in a.folder,
        "url": f"{a.base}/files/{a.app}/{a.folder}/{a.name}",
        "sha256": hashlib.sha256(data).hexdigest(),
        "size": len(data),
        "published_at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "min_supported_version": min_supported,
        "mandatory": bool(notes.get("mandatory", False)),
        "notes": {"en": (notes.get("notes") or {}).get("en", ""), "ar": (notes.get("notes") or {}).get("ar", "")},
    }
    text = json.dumps(release, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    os.makedirs(a.out, exist_ok=True)
    out = os.path.join(a.out, a.name + ".release.json")
    open(out, "wb").write(text)
    open(out + ".sig", "w").write(sign(a.key_file, text) + "\n")
    print(f"signed {a.app} {version}+{a.build} ({len(data)} bytes) -> {out}")


if __name__ == "__main__":
    main()
