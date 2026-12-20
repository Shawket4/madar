#!/usr/bin/env bash
# Package ONE Flutter app's Linux bundle as an AppImage that runs on every
# mainstream x86-64 distro (Ubuntu 20.04+, Debian 11+, Fedora 36+, Arch, Mint).
#
#   tool/linux/build-appimage.sh <pos|dashboard|rescue> <version> <out-dir>
#
# Run it after `flutter build linux --release` in that app, on the OLDEST
# system the AppImage must run on: CI builds in an ubuntu:20.04 container
# (glibc 2.31). Everything not in the AppImage excludelist (glibc, libGL, X11,
# fontconfig...) is carried inside, GTK 3 included.
#
# Tools (pinned, checked by SHA-256): tool/linux/fetch-appimage-tools.sh puts
# them in $APPIMAGE_TOOLS. Needs patchelf, file and desktop-file-utils.
#
# The AppImage's layout:
#   usr/bin/<binary>, usr/bin/data/   the Flutter bundle: the engine finds
#   usr/bin/lib/libapp.so             data/ and lib/libapp.so beside the binary
#   usr/lib/                          every other library: the app's own
#                                     (libflutter_linux_gtk, the plugins, the
#                                     Rust core) and what they need. Dart FFI
#                                     opens the core by bare name, found by
#                                     libflutter's $ORIGIN runpath.
#   usr/lib/gstreamer-1.0/            the POS's chime: playbin, the WAV parser
#                                     and the Pulse/ALSA sinks (only those)
set -euo pipefail

app="${1:?usage: build-appimage.sh <pos|dashboard|rescue> <version> <out-dir>}"
version="${2:?version}"
out="${3:?out-dir}"
root="$(cd "$(dirname "$0")/../.." && pwd)"
tools="${APPIMAGE_TOOLS:?set APPIMAGE_TOOLS (tool/linux/fetch-appimage-tools.sh)}"

gst=0
actions=""
case "$app" in
  pos)
    dir=apps/madar bin=madar id=com.madar.cashier file=Madar-POS
    name="Madar Cashier" name_ar="كاشير مدار"
    generic="Point of sale" generic_ar="نقطة بيع"
    comment="Sell, take payments and run the till, online or offline"
    comment_ar="البيع والدفع وإدارة الوردية، متصلاً أو بدون إنترنت"
    categories="Office;Finance;"
    icons=apps/madar/macos/Runner/Assets.xcassets/AppIcon.appiconset
    # The new-order chime (audioplayers plays through GStreamer).
    gst=1
    # Windows has "Send diagnostics.cmd"; here it is a launcher action.
    actions="diagnostics"
    ;;
  dashboard)
    dir=apps/dashboard bin=madar_dashboard id=com.madar.madar_dashboard file=Madar-Dashboard
    name="Madar Dashboard" name_ar="لوحة مدار"
    generic="Business dashboard" generic_ar="لوحة التحكم"
    comment="Run the business: menu, stock, staff and reports"
    comment_ar="أدِر عملك: القائمة والمخزون والفريق والتقارير"
    categories="Office;Finance;"
    icons=apps/dashboard/macos/Runner/Assets.xcassets/AppIcon.appiconset
    ;;
  rescue)
    dir=apps/rescue bin=madar_rescue id=com.madar.rescue file=Madar-Rescue
    name="Madar Rescue" name_ar="إنقاذ مدار"
    generic="Till data rescue" generic_ar="إنقاذ بيانات الكاشير"
    comment="Copy the till's queued sales off this computer"
    comment_ar="انسخ المبيعات المعلّقة من هذا الجهاز"
    categories="Utility;"
    icons=apps/madar/macos/Runner/Assets.xcassets/AppIcon.appiconset
    ;;
  *) echo "unknown app: $app" >&2; exit 2 ;;
esac

bundle="$root/$dir/build/linux/x64/release/bundle"
[ -x "$bundle/$bin" ] || { echo "no bundle at $bundle (flutter build linux --release first)" >&2; exit 1; }
for t in linuxdeploy-x86_64.AppImage linuxdeploy-plugin-gtk.sh appimagetool-x86_64.AppImage runtime-x86_64; do
  [ -e "$tools/$t" ] || { echo "missing $tools/$t (tool/linux/fetch-appimage-tools.sh)" >&2; exit 1; }
done
# No FUSE in containers: the tool AppImages run extracted.
export APPIMAGE_EXTRACT_AND_RUN=1

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
appdir="$work/AppDir"
mkdir -p "$appdir/usr/bin" "$appdir/usr/lib" "$appdir/usr/share/applications"

# 1. The Flutter bundle, beside the binary as the engine expects it.
cp -a "$bundle/." "$appdir/usr/bin/"
# sentry-native's own install rules leave CMake package files in the bundle.
rm -rf "$appdir/usr/bin/lib/cmake"

# 2. Desktop entry and icons (one icon set for every platform: the macOS one).
desktop="$appdir/usr/share/applications/$id.desktop"
{
  echo "[Desktop Entry]"
  echo "Type=Application"
  echo "Name=$name"
  echo "Name[ar]=$name_ar"
  echo "GenericName=$generic"
  echo "GenericName[ar]=$generic_ar"
  echo "Comment=$comment"
  echo "Comment[ar]=$comment_ar"
  echo "Exec=$bin"
  echo "Icon=$id"
  echo "Terminal=false"
  echo "Categories=$categories"
  echo "StartupNotify=true"
  # GTK names the window by the application id (g_set_prgname in the runner).
  echo "StartupWMClass=$id"
  echo "X-AppImage-Version=$version"
  if [ "$actions" = diagnostics ]; then
    echo "Actions=diagnostics;"
    echo
    echo "[Desktop Action diagnostics]"
    echo "Name=Diagnostics"
    echo "Name[ar]=التشخيص"
    echo "Exec=$bin --madar-diagnostics"
  fi
} > "$desktop"
for s in 16 32 64 128 256 512; do
  install -Dm644 "$root/$icons/app_icon_$s.png" "$appdir/usr/share/icons/hicolor/${s}x${s}/apps/$id.png"
done

# 3. GStreamer for the POS chime: only the elements a WAV through playbin
#    needs, so the AppImage does not carry the whole plugin set. The plugins
#    come from the build system (ubuntu:20.04 in CI); linuxdeploy-plugin-
#    gstreamer copies them, their helpers and the AppRun hook.
if [ "$gst" = 1 ]; then
  sys_plugins="/usr/lib/$(uname -m)-linux-gnu/gstreamer-1.0"
  [ -d "$sys_plugins" ] || sys_plugins=/usr/lib64/gstreamer-1.0
  staged="$work/gst-plugins"
  mkdir -p "$staged"
  for p in coreelements playback typefindfunctions app audioconvert audioresample volume \
           wavparse autodetect audiofx pulseaudio alsa; do
    if [ -f "$sys_plugins/libgst$p.so" ]; then
      cp "$sys_plugins/libgst$p.so" "$staged/"
    else
      echo "missing GStreamer plugin libgst$p.so in $sys_plugins" >&2
      exit 1
    fi
  done
  export GSTREAMER_PLUGINS_DIR="$staged"
  # Keep both helpers (gst-plugin-scanner, gst-ptp-helper): the plugin's AppRun
  # hook ends on `[ -n "$GST_PTP_HELPER" ] && export ...`, so without the PTP
  # helper the hook returns 1 and AppRun (set -e) exits before the app starts.
  # The bundled GStreamer keeps its own plugin registry, never the system's.
  mkdir -p "$appdir/apprun-hooks"
  cat > "$appdir/apprun-hooks/madar-gstreamer-registry.sh" <<EOF
export GST_REGISTRY_1_0="\${XDG_CACHE_HOME:-\$HOME/.cache}/$id/gstreamer-registry.bin"
mkdir -p "\$(dirname "\$GST_REGISTRY_1_0")" 2>/dev/null || true
EOF
  cp "$tools/linuxdeploy-plugin-gstreamer.sh" "$work/"
fi

# 4. linuxdeploy: the app's own libraries into usr/lib with everything they
#    need, GTK's modules and settings through the gtk plugin. libapp.so (the
#    compiled Dart) stays where the engine looks for it; crashpad_handler (the
#    POS's crash reporter, found by sentry at usr/bin/bin/) gets its libraries.
cp "$tools/linuxdeploy-plugin-gtk.sh" "$work/"
chmod +x "$work"/linuxdeploy-plugin-*.sh
libs=()
for f in "$appdir/usr/bin/lib/"*.so; do
  [ "$(basename "$f")" = libapp.so ] && continue
  libs+=(--library "$f")
done
extra=()
[ -x "$appdir/usr/bin/bin/crashpad_handler" ] && extra+=(--deploy-deps-only "$appdir/usr/bin/bin/crashpad_handler")
plugins=(--plugin gtk)
[ "$gst" = 1 ] && plugins+=(--plugin gstreamer)
(
  cd "$work"
  export PATH="$work:$PATH"
  export DEPLOY_GTK_VERSION=3
  "$tools/linuxdeploy-x86_64.AppImage" --appdir "$appdir" \
    --executable "$appdir/usr/bin/$bin" \
    "${libs[@]}" "${extra[@]}" \
    --desktop-file "$desktop" \
    --icon-file "$appdir/usr/share/icons/hicolor/256x256/apps/$id.png" \
    "${plugins[@]}"
)

# 5. The app's libraries now live in usr/lib; drop the bundle's copies.
for f in "$appdir/usr/bin/lib/"*.so; do
  [ "$(basename "$f")" = libapp.so ] && continue
  rm -f "$f"
done
rm -f "$appdir/usr/bin/lib/crashpad_handler"
# The binary finds its libraries in usr/lib (linuxdeploy set this; checked).
rpath="$(patchelf --print-rpath "$appdir/usr/bin/$bin")"
case "$rpath" in *'$ORIGIN/../lib'*) ;; *) echo "unexpected rpath on $bin: $rpath" >&2; exit 1 ;; esac
# Nothing may still point into the build machine.
if find "$appdir" -type f -name '*.so*' -exec patchelf --print-rpath {} \; 2>/dev/null | grep -q '/home/\|/__w/\|/github/'; then
  echo "a library still has a build-machine rpath" >&2
  exit 1
fi

# 6. The AppImage, with the static runtime (no libfuse2 needed on the host).
mkdir -p "$out"
target="$out/$file-$version-linux-x86_64.AppImage"
ARCH=x86_64 VERSION="$version" "$tools/appimagetool-x86_64.AppImage" \
  --runtime-file "$tools/runtime-x86_64" --no-appstream \
  "$appdir" "$target"
chmod +x "$target"
ls -l "$target"
