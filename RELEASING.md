# Releasing the Windows apps (over-the-air updates)

The POS (`apps/madar`, tag `vX.Y.Z`, `deploy.yml`) and the Flutter dashboard
(`apps/dashboard`, tag `dash-vX.Y.Z`, `dashboard-release.yml`) update themselves
on Windows. Tags are cut by the tagging agent; push to main only.

## What's new, in every app

Nobody writes it: the GitHub release and TestFlight's "What to Test" list the
names of the commits since the app's last release that touched the app
(`.github/scripts/whats_new.py`, `testflight-notes.yml`). So name a commit for
the person who will read it. Merges, version bumps and `ci:`, `chore:`, `docs:`,
`test:`, `build:`, `style:`, `refactor:` are left out, and `Tayar: …` is listed
for Tayar only. See it before a release:

    python3 .github/scripts/whats_new.py --app pos

An App Store page that is open for the same version gets the same words when its
"What's New" is empty.

**Tayar releases itself from main:** merge a new `version:` in
`apps/tayar/pubspec.yaml`; `tayar-from-main.yml` tags it, and the GitHub release
and the TestFlight upload follow. The other apps are still released by a tag.

## Cut a release

1. Bump `version:` in the app's `pubspec.yaml` (`0.22.0+1`; CI sets the build
   number to the run number). The tag must match: `v0.22.0` or `dash-v0.22.0`.
2. Write `apps/<app>/release_notes/<version>.json` (copy `TEMPLATE.json`):
   - `notes.en`, `notes.ar`: shown in the update prompt and in Settings;
   - `min_supported_version` (`"0.21.8"` or `null`): builds below it must update
     (a blocking screen, once no order is in progress);
   - `mandatory` (`true`/`false`): every older build must update.
   Missing file: the update says What's new from the commit names, in English;
   an Arabic till says only that there are fixes and improvements.
3. Push; the tag starts CI. For Windows it then, with no hand step:
   - builds the zip with `madar-updater.exe` beside the exe;
   - signs `release.json` with `UPDATE_SIGNING_KEY` (`tool/ota/make_release.py`;
     it refuses a tag/pubspec mismatch or a key the apps would not trust);
   - **gates** it: on a windows-2025 runner the PREVIOUS stable build updates
     itself to this one through its own shipped code (`tool/ota/gate.ps1`,
     `e2e.ps1`). If that fails the update is not published (the zip still is);
   - attaches `downloads.json` to the GitHub release (`.github/scripts/stage-downloads.sh`,
     `attach-downloads.sh`): every file's downloads name, size and SHA-256, the
     gate's verdict and, only when the gate let it through, the signed
     `.release.json` + `.sig`. The box PULLS it (`tool/downloads/madar-downloads-pull`,
     a timer every 5 minutes): it checks each file, puts it under
     `files/<product>/<version>/` (a published version is never overwritten) and
     runs its rebuild, which writes the channels
     `/updates/<pos|dashboard>/windows/{stable,beta,history}.json`. The box never
     signs; it places a signed update only when `downloads.json` says the gate
     passed and the update names the published zip's bytes.
4. Tills check at launch and every 6 h, download in the background, offer
   "Restart now" (POS: only with no sale open and no till open) and otherwise
   install when the app is closed. They never restart on their own.

**Beta first:** tag `v0.22.0-beta.1` (pubspec stays `0.22.0`). Only tills with
Settings > Updates > Beta updates on take it; the stable channel skips it. The
stable tag that follows has a higher build number, so beta tills move on to it.

**The first OTA release** is installed by hand once on every till: close the
app, delete `%USERPROFILE%\Desktop\Madar`, unzip the new zip into a fresh
`Desktop\Madar`. Every later release arrives by itself.

## Never back: roll forward

There is no downgrade. An older core on a store a newer one migrated opens it
read-only (it cannot sell), so a bad release is fixed by a newer one. A build
that never starts is put back automatically on each till by the helper and is
never offered again (`bad-<version>+<build>`).

**Server gate (optional):** `INSERT INTO client_version_policy (app, platform,
min_supported, download_url) VALUES ('pos', 'windows', '0.22.0',
'https://downloads.madar-pos.cloud/?app=pos')` (MadarRust `version_gate.rs`).
Only builds that send `X-Madar-Capabilities: upgrade-required` (these OTA
builds) get a 426 on the pull and catalog reads; every other build is served
and nudged with `X-Madar-Upgrade: required`. Writes always pass.

## On a till

- App: `%USERPROFILE%\Desktop\Madar` (the exe path never changes; firewall
  rules stay). Data: `%APPDATA%\com.madar\madar` (untouched by updates).
- Updates: `%LOCALAPPDATA%\Madar\<pos|dashboard>\`: `staged`, `previous` (the
  build before), `failed`, `updater\madar-updater.exe`, `update.log`,
  `last-result.json`.
- "Windows blocked the update": Controlled folder access. Allow
  `%LOCALAPPDATA%\Madar\pos\updater\madar-updater.exe` in Windows Security >
  Ransomware protection; it retries at the next close.
- Back to the build before, by hand: close the app, rename `Desktop\Madar` to
  `Madar.bad`, move `%LOCALAPPDATA%\Madar\pos\previous` to `Desktop\Madar`.
- A power cut in the middle of a swap: `madar-updater.exe --recover --install
  "%USERPROFILE%\Desktop\Madar" --root "%LOCALAPPDATA%\Madar\pos"` (the next
  update also does this first).

## Keys

The public key is `UPDATE_PUBLIC_KEY` in `rust-core/crates/madar-core/src/updates.rs`.
The private key is the GitHub secret `UPDATE_SIGNING_KEY` (Shawket4/madar) and
the owner's password-manager copy; never in a repo. Rotating it: ship one
release, signed with the old key, whose core carries the new public key; sign
from then on with the new one.

## Tests

`.github/workflows/ota-windows.yml` runs on a windows-2025 runner: the helper's
swap tests (locks, access denied, long and Arabic paths, `Desktop\Madar`), the
core's update tests, and a real update between two builds of the commit (at
close, with Restart now, and to a broken build that is rolled back), signed
with a throwaway key. Follow-up: Authenticode-sign the exe, the DLLs and the
helper (SmartScreen, antivirus); `WINDOWS_CERT_PFX` is already wired for the
dashboard.
