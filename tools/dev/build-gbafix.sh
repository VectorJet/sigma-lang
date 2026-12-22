#!/bin/sh
# tools/dev/build-gbafix.sh — gbafix, which writes a GBA ROM's header (logo,
# title, checksum) for tools/gba/build_rom.sh. Distributions do not package
# it: this clones devkitPro's gba-tools into a temp dir, compiles the one
# file and installs it. Does nothing when gbafix is there already. Run via
# `make install-deps <distro> dev` or directly.
#   GBATOOLS_REF  tag (default v1.2.0)
#   PREFIX        install prefix (default /usr/local)
set -eu
GBATOOLS_REF=${GBATOOLS_REF:-v1.2.0}
PREFIX=${PREFIX:-/usr/local}
SUDO=${SUDO-}; [ "$(id -u)" = 0 ] || [ -n "$SUDO" ] || SUDO=sudo
[ -w "$PREFIX/bin" ] && SUDO=

if command -v gbafix >/dev/null 2>&1 || [ -x /opt/devkitpro/tools/bin/gbafix ]; then
    echo "gbafix: already installed"
    exit 0
fi
tmp=$(mktemp -d "${TMPDIR:-/tmp}/sigma-gbafix.XXXXXX")
trap 'rm -rf "$tmp"' EXIT INT TERM
git -c advice.detachedHead=false clone -q --depth 1 --branch "$GBATOOLS_REF" \
    https://github.com/devkitPro/gba-tools.git "$tmp/gba-tools"
cc -O2 -w -o "$tmp/gbafix" "$tmp/gba-tools/src/gbafix.c"
$SUDO install -D -m 755 "$tmp/gbafix" "$PREFIX/bin/gbafix"
echo "gbafix: installed $GBATOOLS_REF to $PREFIX/bin/gbafix"
