#!/usr/bin/env python3
"""End-to-end tests of the downloads pull: CI's stage-downloads.sh makes a
release's downloads.json from fake artifacts, a fake GitHub serves it, and
madar-downloads-pull must put on the box exactly the tree the SSH push uploads.

    python3 -I tool/downloads/test_pull.py
    MADAR_REBUILD=/path/to/madar-downloads-rebuild python3 -I tool/downloads/test_pull.py

Needs bash and jq (stage-downloads.sh). With MADAR_REBUILD (the box's script,
MadarDashboard downloads/scripts/manifest.py) the update channels are checked
too; without it a stub rebuild stands in.
"""
import hashlib, http.server, json, os, shutil, subprocess, sys, tempfile, threading, unittest

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
PULL = os.path.join(HERE, "madar-downloads-pull")
STAGE = os.path.join(REPO, ".github", "scripts", "stage-downloads.sh")
REBUILD = os.environ.get("MADAR_REBUILD", "")


def sha(b):
    return hashlib.sha256(b).hexdigest()


def rb(p):
    with open(p, "rb") as f:
        return f.read()


def wb(p, data):
    with open(p, "wb") as f:
        f.write(data if isinstance(data, bytes) else data.encode())


class FakeGitHub(http.server.ThreadingHTTPServer):
    """GET /repos/Shawket4/madar/releases (with ETag) and /dl/<tag>/<asset>."""

    def __init__(self):
        super().__init__(("127.0.0.1", 0), Handler)
        self.releases = []  # [{tag, assets: {name: bytes}, missing: set(), digest_override: {}}]
        self.list_calls = 0
        self.downloads = []

    @property
    def base(self):
        return f"http://127.0.0.1:{self.server_address[1]}"

    def listing(self):
        out = []
        for i, r in enumerate(self.releases):
            assets = []
            for j, (name, data) in enumerate(sorted(r["assets"].items())):
                assets.append({"id": 1000 * i + j + r.get("generation", 0) * 100, "name": name, "size": len(data),
                               "state": "starter" if name in r.get("uploading", ()) else "uploaded",
                               "digest": r.get("digest_override", {}).get(name, "sha256:" + sha(data)),
                               "updated_at": "2026-12-18T16:12:38Z",
                               "browser_download_url": f"{self.base}/dl/{r['tag']}/{name}"})
            out.append({"tag_name": r["tag"], "draft": False, "prerelease": False,
                        "published_at": "2026-12-18T16:12:30Z", "assets": assets})
        return json.dumps(out).encode()


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def do_GET(self):
        s = self.server
        if self.path.startswith("/repos/Shawket4/madar/releases"):
            s.list_calls += 1
            body = s.listing()
            etag = '"%s"' % sha(body)[:16]
            if self.headers.get("If-None-Match") == etag:
                self.send_response(304)
                self.end_headers()
                return
            self.send_response(200)
            self.send_header("ETag", etag)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        if self.path.startswith("/dl/"):
            _, _, tag, name = self.path.split("/", 3)
            r = next(r for r in s.releases if r["tag"] == tag)
            data = r.get("serve_override", {}).get(name, r["assets"][name])
            s.downloads.append(name)
            self.send_response(200)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            self.wfile.write(data)
            return
        self.send_response(404)
        self.end_headers()


class PullTest(unittest.TestCase):
    def setUp(self):
        self.t = tempfile.mkdtemp(prefix="dl-pull-test-")
        self.gh = FakeGitHub()
        threading.Thread(target=self.gh.serve_forever, daemon=True).start()
        self.root = os.path.join(self.t, "www")
        os.makedirs(os.path.join(self.root, "files"))
        self.state = os.path.join(self.t, "state")
        self.log = os.path.join(self.t, "pull.log")
        self.rebuild = REBUILD
        if not self.rebuild:
            self.rebuild = os.path.join(self.t, "rebuild-stub")
            with open(self.rebuild, "w") as f:
                f.write("#!/bin/sh\necho rebuilt \"$1\" >> \"$1/rebuilt\"\n")
            os.chmod(self.rebuild, 0o755)

    def tearDown(self):
        self.gh.shutdown()
        self.gh.server_close()
        shutil.rmtree(self.t, ignore_errors=True)

    # A POS release as CI makes it: artifacts, the signed update, stage-downloads.sh.
    def make_pos(self, version="9.9.9", verdict="passed", ota_names_zip=True, tag=None):
        tag = tag or "v" + version
        rt = os.path.join(self.t, "rt-" + tag)
        art = os.path.join(rt, "artifacts")
        files = {"android-apk/app-arm64-v8a-release.apk": b"arm64" * 1000,
                 "android-apk/app-armeabi-v7a-release.apk": b"armv7" * 1000,
                 "android-aab/app-release.aab": b"aab" * 2000,
                 "macos-build/MadarPOS-macOS.zip": b"mac" * 3000,
                 "windows-build/MadarPOS-Windows.zip": (b"win" + version.encode()) * 3000}
        for p, b in files.items():
            os.makedirs(os.path.dirname(os.path.join(art, p)), exist_ok=True)
            wb(os.path.join(art, p), b)
        zipb = files["windows-build/MadarPOS-Windows.zip"]
        zipname = f"Madar-POS-{version}-windows.zip"
        ota = os.path.join(rt, "ota")
        os.makedirs(ota)
        release = {"schema": 1, "app": "pos", "platform": "windows", "version": version.split("-")[0], "build": 7,
                   "tag": tag, "prerelease": "-" in version,
                   "url": f"https://downloads.madar-pos.cloud/files/pos/{version}/{zipname}",
                   "sha256": sha(zipb if ota_names_zip else b"other"), "size": len(zipb),
                   "published_at": "2026-12-18T16:00:00Z", "min_supported_version": None, "mandatory": False,
                   "notes": {"en": "", "ar": ""}}
        text = json.dumps(release, separators=(",", ":")).encode()
        wb(os.path.join(ota, zipname + ".release.json"), text)
        wb(os.path.join(ota, zipname + ".release.json.sig"), "ab" * 64 + "\n")
        env = dict(os.environ, RUNNER_TEMP=rt, TAG=tag, VERDICT=verdict)
        subprocess.run(["bash", STAGE, "pos", "Madar-POS", version, art, ota], env=env, check=True,
                       stdout=subprocess.DEVNULL)
        assets = {os.path.basename(p): b for p, b in files.items()}
        rel = os.path.join(rt, "dl-release")
        for n in os.listdir(rel):
            assets[n] = rb(os.path.join(rel, n))
        return {"tag": tag, "assets": assets, "staged": os.path.join(rt, "dl", "pos", version)}

    def pull(self, *args, ok=True):
        env = dict(os.environ, MADAR_PULL_API=self.gh.base)
        r = subprocess.run([sys.executable, "-I", PULL, "--root", self.root, "--state", self.state,
                            "--lock", os.path.join(self.t, "rebuild.lock"), "--rebuild", self.rebuild,
                            "--log-file", self.log, "--min-free-gb", "0", *args],
                           env=env, capture_output=True, text=True)
        if ok is not None:
            self.assertEqual(r.returncode, 0 if ok else 1, r.stdout + r.stderr)
        return r.stdout + r.stderr

    def tree(self, d):
        out = {}
        for n in sorted(os.listdir(d)):
            out[n] = rb(os.path.join(d, n))
        return out

    # ── tests ──────────────────────────────────────────────────────────────
    def test_pull_puts_exactly_the_push_tree(self):
        rel = self.make_pos()
        self.gh.releases = [rel]
        out = self.pull()
        self.assertIn("published 7 file(s)", out)
        got = self.tree(os.path.join(self.root, "files", "pos", "9.9.9"))
        self.assertEqual(got, self.tree(rel["staged"]), "the pulled tree is the SSH push's tree, byte for byte")
        self.assertIn("Madar-POS-9.9.9-windows.zip.release.json", got)
        side = got["Madar-POS-9.9.9-android-arm64.apk.sha256"].decode()
        self.assertEqual(side, f"{sha(b'arm64' * 1000)}  Madar-POS-9.9.9-android-arm64.apk\n")
        st = os.stat(os.path.join(self.root, "files", "pos", "9.9.9", "Madar-POS-9.9.9-macos.zip"))
        self.assertEqual(oct(st.st_mode & 0o777), "0o644")
        self.assertEqual(int(st.st_mtime), 1797610358)  # the asset's updated_at
        if REBUILD:
            stable = json.loads(rb(os.path.join(self.root, "files", "updates", "pos", "windows", "stable.json")))
            self.assertEqual(stable["version"], "9.9.9")
            self.assertTrue(os.path.islink(os.path.join(self.root, "files", "pos", "latest", "Madar-POS-latest-windows.zip")))
        self.assertFalse(os.listdir(os.path.join(self.root, ".pull-staging")), "staging left empty")

    def test_a_fresh_root_gets_its_folders(self):
        os.rmdir(os.path.join(self.root, "files"))
        rel = self.make_pos()
        self.gh.releases = [rel]
        self.pull()
        self.assertEqual(self.tree(os.path.join(self.root, "files", "pos", "9.9.9")), self.tree(rel["staged"]))
        self.assertEqual(oct(os.stat(os.path.join(self.root, "files", "pos")).st_mode & 0o777), "0o755")

    def test_second_run_is_a_304_and_touches_nothing(self):
        self.gh.releases = [self.make_pos()]
        self.pull()
        n = len(self.gh.downloads)
        out = self.pull()
        self.assertIn("no new releases", out)
        self.assertEqual(len(self.gh.downloads), n)
        # A changed list (download counts move) but the same downloads.json: no download either.
        self.gh.releases.append({"tag": "v0.1.0", "assets": {"x.apk": b"x"}})
        out = self.pull()
        self.assertEqual(len(self.gh.downloads), n, out)

    def rebuild_works(self, works):
        with open(self.rebuild, "w") as f:
            f.write("#!/bin/sh\n" + ('echo x >> "$1/rebuilt"\n' if works else "echo 'No space left on device' >&2; exit 1\n"))

    @unittest.skipIf(REBUILD, "needs the stub rebuild")
    def test_a_failed_rebuild_is_run_again_until_it_succeeds(self):
        rebuilt = lambda: len(rb(os.path.join(self.root, "rebuilt")).split())
        self.gh.releases = [self.make_pos()]
        self.rebuild_works(False)
        self.assertIn("rebuild failed", self.pull(ok=False))
        self.assertIn("rebuild failed", self.pull(ok=False))
        self.rebuild_works(True)
        self.pull()
        self.pull()
        self.assertEqual(rebuilt(), 1, "once it succeeds it is not run again")
        # After a failure under --tag the list is still unchanged for the timer's next run (a 304).
        os.unlink(os.path.join(self.root, "files", "pos", "9.9.9", "Madar-POS-9.9.9-macos.zip"))
        self.rebuild_works(False)
        self.pull("--tag", "v9.9.9", ok=False)
        self.rebuild_works(True)
        self.pull("--dry-run")
        self.assertEqual(rebuilt(), 1, "a dry run rebuilds nothing")
        self.assertIn("no new releases", self.pull())
        self.assertEqual(rebuilt(), 2)

    def test_waits_while_an_asset_is_uploading(self):
        rel = self.make_pos()
        rel["uploading"] = {"MadarPOS-macOS.zip"}
        self.gh.releases = [rel]
        out = self.pull()
        self.assertIn("waiting", out)
        self.assertFalse(os.path.exists(os.path.join(self.root, "files", "pos", "9.9.9")), "nothing half-published")
        rel["uploading"] = set()
        out = self.pull()
        self.assertIn("published 7 file(s)", out)

    def test_failed_gate_publishes_the_files_but_no_update(self):
        rel = self.make_pos(verdict="failed")
        self.assertNotIn("Madar-POS-9.9.9-windows.zip.release.json", rel["assets"], "CI attaches no update")
        self.gh.releases = [rel]
        self.pull()
        got = self.tree(os.path.join(self.root, "files", "pos", "9.9.9"))
        self.assertIn("Madar-POS-9.9.9-windows.zip", got)
        self.assertNotIn("Madar-POS-9.9.9-windows.zip.release.json", got)
        self.assertEqual(got, self.tree(rel["staged"]))
        if REBUILD:
            self.assertFalse(os.path.exists(os.path.join(self.root, "files", "updates", "pos", "windows", "stable.json")))

    def test_update_attached_without_a_passing_verdict_is_never_placed(self):
        # Belt and braces: even if a workflow ever attached the signed files, the box needs the verdict.
        rel = self.make_pos()
        m = json.loads(rel["assets"]["downloads.json"])
        m["ota"]["verdict"] = "failed"
        rel["assets"]["downloads.json"] = json.dumps(m).encode()
        self.gh.releases = [rel]
        self.pull()
        self.assertNotIn("Madar-POS-9.9.9-windows.zip.release.json",
                         os.listdir(os.path.join(self.root, "files", "pos", "9.9.9")))

    def test_update_naming_other_bytes_is_refused(self):
        rel = self.make_pos()
        zipname = "Madar-POS-9.9.9-windows.zip"
        # A signed release for other bytes, with downloads.json updated to match it.
        m = json.loads(rel["assets"]["downloads.json"])
        bad = json.loads(rel["assets"][zipname + ".release.json"])
        bad["sha256"] = sha(b"something else")
        b = json.dumps(bad, separators=(",", ":")).encode()
        rel["assets"][zipname + ".release.json"] = b
        m["ota"]["release"].update(size=len(b), sha256=sha(b))
        rel["assets"]["downloads.json"] = json.dumps(m).encode()
        self.gh.releases = [rel]
        out = self.pull(ok=False)
        self.assertIn("does not name the published", out)
        names = os.listdir(os.path.join(self.root, "files", "pos", "9.9.9"))
        self.assertIn(zipname, names)
        self.assertNotIn(zipname + ".release.json", names)
        self.assertNotIn(zipname + ".release.json.sig", names)
        self.assertIn("does not name the published", rb(self.log).decode())

    def test_bytes_that_are_not_the_named_ones_are_refused_once(self):
        rel = self.make_pos()
        rel["serve_override"] = {"app-release.aab": b"tampered" * 750}  # same size, other bytes
        rel["digest_override"] = {"app-release.aab": "sha256:" + sha(b"tampered" * 750)}
        self.gh.releases = [rel]
        out = self.pull(ok=False)
        self.assertIn("refused", out)
        self.assertFalse(os.path.exists(os.path.join(self.root, "files", "pos", "9.9.9")), "nothing published")
        n = len(self.gh.downloads)
        out = self.pull()  # remembered as refused: no re-download every 5 minutes
        self.assertEqual(len(self.gh.downloads), n, out)

    def test_github_digest_must_agree(self):
        rel = self.make_pos()
        rel["digest_override"] = {"MadarPOS-macOS.zip": "sha256:" + "0" * 64}
        self.gh.releases = [rel]
        out = self.pull(ok=False)
        self.assertIn("GitHub's digest", out)

    def test_published_bytes_are_never_replaced(self):
        rel = self.make_pos()
        d = os.path.join(self.root, "files", "pos", "9.9.9")
        os.makedirs(d)
        wb(os.path.join(d, "Madar-POS-9.9.9-windows.zip"), b"first build")
        wb(os.path.join(d, "Madar-POS-9.9.9-windows.zip.sha256"), sha(b"first build") + "  Madar-POS-9.9.9-windows.zip\n")
        self.gh.releases = [rel]
        out = self.pull(ok=False)  # its signed update names the other zip: refused, files still go up
        self.assertEqual(rb(os.path.join(d, "Madar-POS-9.9.9-windows.zip")), b"first build")
        self.assertIn("kept the box's Madar-POS-9.9.9-windows.zip", out)
        self.assertNotIn("Madar-POS-9.9.9-windows.zip.release.json", os.listdir(d))
        self.assertIn("Madar-POS-9.9.9-macos.zip", os.listdir(d))

    def test_a_push_cut_short_gets_its_sidecar(self):
        rel = self.make_pos()
        d = os.path.join(self.root, "files", "pos", "9.9.9")
        os.makedirs(d)
        shutil.copy(os.path.join(rel["staged"], "Madar-POS-9.9.9-android-arm64.apk"), d)
        self.gh.releases = [rel]
        self.pull()
        self.assertEqual(self.tree(d), self.tree(rel["staged"]))

    def test_an_empty_sidecar_is_a_missing_one(self):
        rel = self.make_pos()
        d = os.path.join(self.root, "files", "pos", "9.9.9")
        os.makedirs(d)
        shutil.copy(os.path.join(rel["staged"], "Madar-POS-9.9.9-macos.zip"), d)
        wb(os.path.join(d, "Madar-POS-9.9.9-macos.zip.sha256"), "")
        self.gh.releases = [rel]
        self.pull()
        self.assertEqual(self.tree(d), self.tree(rel["staged"]))

    def test_release_without_downloads_json_is_left_to_the_push(self):
        self.gh.releases = [{"tag": "v1.0.0", "assets": {"app-release.aab": b"x"}},
                            {"tag": "kitchen-v0.1.0", "assets": {"MadarKitchen-0.1.0.apk": b"x"}}]
        out = self.pull()
        self.assertEqual(os.listdir(os.path.join(self.root, "files")), [])
        self.assertNotIn("published", out)

    def test_unsafe_names_are_refused(self):
        rel = self.make_pos()
        m = json.loads(rel["assets"]["downloads.json"])
        m["files"][0]["name"] = "../../etc/x"
        rel["assets"]["downloads.json"] = json.dumps(m).encode()
        self.gh.releases = [rel]
        out = self.pull(ok=False)
        self.assertIn("refused", out)
        self.assertFalse(os.path.exists(os.path.join(self.root, "files", "pos")))

    def test_downloads_json_for_another_release_is_refused(self):
        rel = self.make_pos()
        rel["tag"] = "v9.9.8"
        self.gh.releases = [rel]
        out = self.pull(ok=False)
        self.assertIn("not pos 9.9.8", out)

    def test_dry_run_changes_nothing(self):
        self.gh.releases = [self.make_pos()]
        out = self.pull("--dry-run")
        self.assertIn("would publish 5 file(s) + 2 update file(s)", out)
        self.assertEqual(os.listdir(os.path.join(self.root, "files")), [])

    def test_tag_reruns_a_handled_release(self):
        self.gh.releases = [self.make_pos()]
        self.pull()
        os.unlink(os.path.join(self.root, "files", "pos", "9.9.9", "Madar-POS-9.9.9-macos.zip"))
        out = self.pull()
        self.assertNotIn("published", out)  # done marker: not looked at again
        out = self.pull("--tag", "v9.9.9")
        self.assertIn("published 1 file(s): Madar-POS-9.9.9-macos.zip", out)

    def test_staff_and_kitchen_names(self):
        for product, base, prefix, files in [
            ("dawam", "Dawam", "staff-v", {"dawam-android-apk/app-arm64-v8a-release.apk": b"a" * 100,
                                           "dawam-android-aab/app-release.aab": b"b" * 100}),
            ("kitchen", "Madar-Kitchen", "kitchen-v", {"kitchen-android/MadarKitchen-0.1.9.apk": b"c" * 100,
                                                       "kitchen-android/MadarKitchen-0.1.9.aab": b"d" * 100})]:
            rt = os.path.join(self.t, "rt-" + product)
            art = os.path.join(rt, "artifacts")
            for p, b in files.items():
                os.makedirs(os.path.dirname(os.path.join(art, p)), exist_ok=True)
                wb(os.path.join(art, p), b)
            subprocess.run(["bash", STAGE, product, base, "0.1.9", art],
                           env=dict(os.environ, RUNNER_TEMP=rt, TAG=prefix + "0.1.9"), check=True, stdout=subprocess.DEVNULL)
            assets = {os.path.basename(p): b for p, b in files.items()}
            assets["downloads.json"] = rb(os.path.join(rt, "dl-release", "downloads.json"))
            self.assertIsNone(json.loads(assets["downloads.json"])["ota"])
            self.gh.releases.append({"tag": prefix + "0.1.9", "assets": assets, "staged": os.path.join(rt, "dl", product, "0.1.9")})
        self.pull()
        for r, product in zip(self.gh.releases, ("dawam", "kitchen")):
            self.assertEqual(self.tree(os.path.join(self.root, "files", product, "0.1.9")), self.tree(r["staged"]))


if __name__ == "__main__":
    unittest.main(verbosity=2)
