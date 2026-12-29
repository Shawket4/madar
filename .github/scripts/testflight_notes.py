#!/usr/bin/env python3
"""Write "What to Test" on a TestFlight build, once Apple shows the build.

    testflight_notes.py --bundle-id com.madar.tayar --build 12 --version 1.1.0 --notes notes.txt

The same words go in "What's New in This Version" of an App Store page that is
open for that version and still has none; words already there are never replaced.

Env: ASC_KEY_P8 (the .p8, base64), ASC_KEY_ID, ASC_ISSUER_ID. Python and openssl
only. Any failure is the caller's to weigh: the build itself is already uploaded.
"""
import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request

API = os.environ.get("ASC_API", "https://api.appstoreconnect.apple.com")
EDITABLE = {"PREPARE_FOR_SUBMISSION", "DEVELOPER_REJECTED", "REJECTED", "METADATA_REJECTED", "INVALID_BINARY"}


def b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b"=")


def raw_signature(der):
    """openssl writes ES256 as DER; a JWT wants r and s, 32 bytes each."""
    at = 2 if der[1] < 0x80 else 3
    out = b""
    for _ in range(2):
        size = der[at + 1]
        out += int.from_bytes(der[at + 2:at + 2 + size], "big").to_bytes(32, "big")
        at += 2 + size
    return out


def token():
    now = int(time.time())
    head = {"alg": "ES256", "kid": os.environ["ASC_KEY_ID"], "typ": "JWT"}
    body = {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"}
    text = b".".join(b64(json.dumps(x).encode()) for x in (head, body))
    with tempfile.NamedTemporaryFile() as f:  # 0600, and gone after
        f.write(base64.b64decode(os.environ["ASC_KEY_P8"]))
        f.flush()
        der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", f.name], input=text,
                             check=True, capture_output=True).stdout
    return (text + b"." + b64(raw_signature(der))).decode()


def call(method, path, body=None, **query):
    url = f"{API}{path}" + (f"?{urllib.parse.urlencode(query)}" if query else "")
    for attempt in range(4):
        req = urllib.request.Request(url, method=method, data=json.dumps({"data": body}).encode() if body else None)
        req.add_header("Authorization", f"Bearer {token()}")
        req.add_header("Content-Type", "application/json")
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                raw = r.read()
                return json.loads(raw) if raw else {}
        except urllib.error.HTTPError as e:
            if e.code not in (429, 500, 502, 503, 504) or attempt == 3:
                sys.exit(f"::error::App Store Connect said {e.code} to {method} {path}: {e.read().decode()[:600]}")
        except urllib.error.URLError as e:
            if attempt == 3:
                sys.exit(f"::error::App Store Connect did not answer: {e.reason}")
        time.sleep(10 * (attempt + 1))


def write(kind, parent, parent_id, field, found, text):
    """On every language already there; in English when there is none."""
    for one in found:
        call("PATCH", f"/v1/{kind}/{one['id']}", {"type": kind, "id": one["id"], "attributes": {field: text}})
    if not found:
        call("POST", f"/v1/{kind}", {
            "type": kind, "attributes": {"locale": "en-US", field: text},
            "relationships": {parent: {"data": {"type": f"{parent}s", "id": parent_id}}}})


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--bundle-id", required=True)
    p.add_argument("--build", required=True)
    p.add_argument("--version", required=True)
    p.add_argument("--notes", required=True)
    p.add_argument("--wait-minutes", type=float, default=45)
    a = p.parse_args()
    text = open(a.notes, encoding="utf-8").read().strip()
    if not text:
        sys.exit("::error::no notes to write")

    apps = [x for x in call("GET", "/v1/apps", **{"filter[bundleId]": a.bundle_id})["data"]
            if x["attributes"]["bundleId"] == a.bundle_id]
    if not apps:
        sys.exit(f"::error::no app {a.bundle_id} on App Store Connect")
    app = apps[0]["id"]

    until = time.time() + a.wait_minutes * 60
    while True:
        builds = call("GET", "/v1/builds", **{
            "filter[app]": app, "filter[version]": a.build, "filter[preReleaseVersion.version]": a.version,
            "filter[preReleaseVersion.platform]": "IOS"})["data"]
        if builds:
            break
        if time.time() > until:
            sys.exit(f"::error::build {a.version} ({a.build}) is not on TestFlight after {a.wait_minutes:g} minutes")
        time.sleep(60)
    build = builds[0]["id"]
    write("betaBuildLocalizations", "build", build, "whatsNew",
          call("GET", f"/v1/builds/{build}/betaBuildLocalizations")["data"], text)
    print(f"TestFlight {a.version} ({a.build}): What to Test is written.")

    for v in call("GET", f"/v1/apps/{app}/appStoreVersions", **{
            "filter[versionString]": a.version, "filter[platform]": "IOS"})["data"]:
        state = v["attributes"].get("appVersionState") or v["attributes"].get("appStoreState")
        if state not in EDITABLE:
            continue
        everything = call("GET", f"/v1/apps/{app}/appStoreVersions", **{"filter[platform]": "IOS", "limit": 2})["data"]
        if len(everything) < 2:
            print("The first App Store version has no What's New.")
            continue
        found = call("GET", f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations")["data"]
        empty = [x for x in found if not (x["attributes"].get("whatsNew") or "").strip()]
        if empty:
            write("appStoreVersionLocalizations", "appStoreVersion", v["id"], "whatsNew", empty, text)
        print(f"App Store {a.version}: What's New written in {len(empty)} of {len(found)} languages.")


if __name__ == "__main__":
    main()
