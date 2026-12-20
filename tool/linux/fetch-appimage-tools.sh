#!/usr/bin/env bash
# The AppImage tools, pinned to a release (or a commit) and checked by SHA-256.
#   tool/linux/fetch-appimage-tools.sh <dir>
# Bump: change the URL, put the new file's `sha256sum` here, and build once.
set -euo pipefail
dir="${1:?usage: fetch-appimage-tools.sh <dir>}"
mkdir -p "$dir"
fetch() { # <name> <url> <sha256>
  if [ ! -f "$dir/$1" ] || ! echo "$3  $dir/$1" | sha256sum -c --quiet - 2>/dev/null; then
    curl -fsSL --retry 3 -o "$dir/$1" "$2"
  fi
  echo "$3  $dir/$1" | sha256sum -c --quiet - || { echo "SHA-256 mismatch: $1" >&2; rm -f "$dir/$1"; exit 1; }
  chmod +x "$dir/$1"
}
fetch linuxdeploy-x86_64.AppImage \
  https://github.com/linuxdeploy/linuxdeploy/releases/download/1-alpha-20251107-1/linuxdeploy-x86_64.AppImage \
  c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d
fetch linuxdeploy-plugin-gtk.sh \
  https://raw.githubusercontent.com/linuxdeploy/linuxdeploy-plugin-gtk/7a3fbc31a9e5075073ff8790f26effbac5f84453/linuxdeploy-plugin-gtk.sh \
  b0f4cbc684a0103a9651f0955b635eaea0096b3a66c0f5a2c2aa337960375171
fetch linuxdeploy-plugin-gstreamer.sh \
  https://raw.githubusercontent.com/linuxdeploy/linuxdeploy-plugin-gstreamer/432af639725bc8b99df12351e86bb2e8a6b3585f/linuxdeploy-plugin-gstreamer.sh \
  d1cf90701047aa9583c274bb66dd82db352255374fbfb8f3c4c89a05fe23bce0
fetch appimagetool-x86_64.AppImage \
  https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage \
  ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
# The static type-2 runtime: the AppImage runs without libfuse2 on the host.
fetch runtime-x86_64 \
  https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64 \
  2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d
echo "AppImage tools ready in $dir"
