#!/usr/bin/env bash
# Diagnostics, per release build: a fresh random secret baked into this build
# (--dart-define=MADAR_DIAG_SECRET) and its SHA-256 registered with the backend
# (MadarRust src/diagnostics/ci.rs), so a dump from this build can be told
# from anything else. The secret leaves the runner only inside the build.
#
#   .github/scripts/diag-secret.sh <platform> <build number>
#
# Env: DIAG_CI_TOKEN (GitHub secret), MADAR_API (default prod).
# Writes MADAR_DIAG_SECRET (masked) to $GITHUB_ENV.
#
# Refuses while madar-diag has no recipients (the owner's public age keys,
# rust-core/crates/madar-diag/src/recipients.rs): such a build could not seal a
# dump at all. Without DIAG_CI_TOKEN the build carries no secret: it still
# saves copies to a file, but cannot send them.
set -euo pipefail

platform="$1"
build="$2"
api="${MADAR_API:-https://api.madar-pos.cloud}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
version="$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' "$root/apps/madar/pubspec.yaml")"

if grep -q 'RECIPIENTS: &\[&str\] = &\[\];' "$root/rust-core/crates/madar-diag/src/recipients.rs"; then
  echo "::error::madar-diag has no recipients: paste the two public keys madar-admin's \"Create key\" shows into rust-core/crates/madar-diag/src/recipients.rs."
  exit 1
fi

if [ -z "${DIAG_CI_TOKEN:-}" ]; then
  echo "::warning::DIAG_CI_TOKEN is not set: this build can save diagnostics to a file but cannot send them."
  echo "MADAR_DIAG_SECRET=" >> "$GITHUB_ENV"
  exit 0
fi

secret="$(openssl rand -hex 32)"
echo "::add-mask::$secret"
if command -v sha256sum >/dev/null; then
  hash="$(printf %s "$secret" | sha256sum | cut -d' ' -f1)"
else
  hash="$(printf %s "$secret" | shasum -a 256 | cut -d' ' -f1)"
fi

body="$(printf '{"app":"pos","platform":"%s","version":"%s","build":%d,"secret_sha256":"%s"}' \
  "$platform" "$version" "$build" "$hash")"
# --retry-all-errors is curl 7.71+; the Linux AppImage builds in ubuntu:20.04
# (curl 7.68), which refuses the option and failed the whole step.
retry_all=""
curl_version="$(curl --version | head -n1 | cut -d' ' -f2)"
curl_major="${curl_version%%.*}"
curl_minor="${curl_version#*.}"
curl_minor="${curl_minor%%.*}"
if [ "$curl_major" -gt 7 ] || { [ "$curl_major" -eq 7 ] && [ "$curl_minor" -ge 71 ]; }; then
  retry_all="--retry-all-errors"
fi
# shellcheck disable=SC2086 # $retry_all is one flag or nothing
status="$(curl -sS -o /dev/null -w '%{http_code}' --retry 3 $retry_all \
  -X POST "$api/internal/diag/releases" \
  -H "Authorization: Bearer $DIAG_CI_TOKEN" \
  -H 'Content-Type: application/json' \
  --data "$body")"
case "$status" in
  200 | 201) echo "Diagnostics secret registered: pos $platform $version+$build." ;;
  *)
    echo "::error::Registering the diagnostics secret failed (HTTP $status); the build would carry a secret the server does not know."
    exit 1
    ;;
esac
echo "MADAR_DIAG_SECRET=$secret" >> "$GITHUB_ENV"
