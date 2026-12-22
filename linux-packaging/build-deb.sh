#!/bin/bash
# Build the Linux desktop .deb of FADM Loop.
#   source env.sh && linux-packaging/build-deb.sh [--no-build]
# Output: deb/fadm_<version>_amd64.deb
# The icon comes from linux-packaging/icon-<size>.png (generated from
# icon-src/fadm-loop-logo-v2.png by icon-src/gen_icons.py).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"
# The bundle must be compiled against an OLD glib/GTK (Ubuntu 22.04: glib 2.72)
# or it will not start on Debian 12 / Ubuntu 22.04 (e.g. missing
# g_once_init_enter_pointer when built on Debian 13). By default we build in
# the Ubuntu 22.04 chroot made by linux-packaging/make-chroots.sh.
JAMMY=$ROOT/linux-packaging/roots/jammy
case "${1:-}" in
  --no-build) ;;
  --host) (cd app && flutter build linux --release) ;;
  *)
    sudo mkdir -p "$JAMMY$ROOT"
    mountpoint -q "$JAMMY$ROOT" || sudo mount --bind "$ROOT" "$JAMMY$ROOT"
    rm -rf app/build/linux
    sudo chroot --userspec=$(id -u):$(id -g) "$JAMMY" env HOME=/tmp \
      PATH=$ROOT/sdk/flutter/bin:/usr/bin:/bin PUB_CACHE=$ROOT/sdk/pub-cache \
      FLUTTER_SUPPRESS_ANALYTICS=true \
      sh -c "git config --global --add safe.directory '*'; cd $ROOT/app && flutter build linux --release"
    ;;
esac
VERSION=$(grep -E '^version:' app/pubspec.yaml | awk '{print $2}' | cut -d+ -f1)
BUNDLE=app/build/linux/x64/release/bundle
PKG=$(mktemp -d /tmp/fadm-deb.XXXX)
mkdir -p "$PKG/DEBIAN" "$PKG/opt/fadm" "$PKG/usr/bin" \
         "$PKG/usr/share/applications" "$PKG/usr/share/doc/fadm"
cp -a "$BUNDLE/." "$PKG/opt/fadm/"
# libdartjni.so comes from the Android-only jni plugin and needs libjvm: not used on Linux.
rm -f "$PKG/opt/fadm/lib/libdartjni.so"
install -m 755 linux-packaging/pkg/fadm-wrapper "$PKG/usr/bin/fadm"
install -m 644 linux-packaging/pkg/fadm.desktop "$PKG/usr/share/applications/fadm.desktop"
for s in 16 24 32 48 64 128 256 512; do
  d="$PKG/usr/share/icons/hicolor/${s}x${s}/apps"
  mkdir -p "$d"
  install -m 644 "linux-packaging/icon-$s.png" "$d/fadm.png"
done
install -m 644 linux-packaging/pkg/copyright "$PKG/usr/share/doc/fadm/copyright"
install -m 644 LICENSE "$PKG/usr/share/doc/fadm/LICENSE"

# Runtime dependencies. Written by hand (not dpkg-shlibdeps) so that the
# package names exist on Debian 12, Ubuntu 22.04 and Ubuntu 24.04 alike
# (24.04's t64 packages "Provide" the old names). Libraries checked with
# readelf -d on the bundle; highest glibc symbol needed: GLIBC_2.34.
# libegl1/libgles2: the Flutter engine dlopens libEGL/libGLESv2.
# libmpv: libmpv2 on Debian 12 / Ubuntu 24.04+, libmpv1 on Ubuntu 22.04.
DEPENDS="libc6 (>= 2.34), libstdc++6, libgcc-s1, zlib1g, libgtk-3-0, libepoxy0, libfontconfig1, libwayland-egl1, libegl1, libgles2, libmpv2 | libmpv1, ffmpeg, rubberband-cli, aubio-tools"
INSTALLED_KB=$(du -sk "$PKG" --exclude=DEBIAN | cut -f1)
cat > "$PKG/DEBIAN/control" << CTRL
Package: fadm
Version: $VERSION
Section: sound
Priority: optional
Architecture: amd64
Maintainer: FADM Loop authors <noreply@example.org>
Installed-Size: $INSTALLED_KB
Depends: $DEPENDS
Recommends: libgl1-mesa-dri, libegl-mesa0, fonts-noto-color-emoji, pulseaudio-utils, alsa-utils
Description: FADM Loop - slowed-down beat loops from live web radio
 Captures a few seconds of a live web radio, slows it down (x1.25 to x3.25 by
 default, pitch kept) with Rubber Band, finds the beats with aubio and cuts a
 loop from the first beat to a random later beat. Choose a mood, the number of
 samples (or record live from the microphone / line in), listen to them and
 keep the ones you like (saved in ~/Music/FADM).
CTRL
mkdir -p deb
OUT="deb/fadm_${VERSION}_amd64.deb"
dpkg-deb --root-owner-group -Zxz -z9 --build "$PKG" "$OUT" >/dev/null
rm -rf "$PKG"
ls -l "$OUT"
sha256sum "$OUT"
dpkg-deb -f "$OUT" Depends
