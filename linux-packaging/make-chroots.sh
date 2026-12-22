#!/bin/bash
# Creates the minimal Debian 12 / Ubuntu 22.04 / Ubuntu 24.04 roots used to
# build (jammy) and test (all three) the .deb. Needs: sudo, mmdebstrap,
# ubuntu-keyring (or its .gpg file).
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p roots; cd roots
UBKR=/usr/share/keyrings/ubuntu-archive-keyring.gpg
[ -f "$UBKR" ] || { apt-get download ubuntu-keyring && dpkg-deb -x ubuntu-keyring_*.deb kr && UBKR=$PWD/kr/usr/share/keyrings/ubuntu-archive-keyring.gpg; }
[ -d bookworm/etc ] || sudo mmdebstrap --variant=minbase bookworm bookworm http://deb.debian.org/debian
for r in jammy noble; do
  [ -d $r/etc ] || sudo mmdebstrap --variant=minbase --keyring="$UBKR" \
    --components=main,universe $r $r http://archive.ubuntu.com/ubuntu
done
# Build deps in the jammy root (oldest glib/GTK => binary runs everywhere).
sudo chroot jammy sh -c 'id box >/dev/null 2>&1 || useradd -u '"$(id -u)"' -m box;
  DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
  clang cmake ninja-build pkg-config libgtk-3-dev git curl unzip xz-utils make libstdc++-12-dev file'
