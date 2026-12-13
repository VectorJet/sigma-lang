#!/bin/sh
# tools/dev/build-qemu.sh — qemu-user with TCG plugins (distro qemu-user is
# built without them), for exact instruction profiles (libinsn, libhotblocks,
# ...). Shallow-clones upstream into a temp dir, builds the linux-user
# targets the suites use on half the cores, installs to PREFIX and removes
# the clone. Run via `make install-deps <distro> qemu` or directly.
#   QEMU_REF     tag or branch (default v10.2.4)
#   PREFIX       install prefix (default /usr/local, ahead of /usr/bin on PATH)
#   QEMU_TARGETS (default x86_64 aarch64 riscv64 arm)
#   JOBS         (default nproc/2, at least 1)
set -eu
QEMU_REF=${QEMU_REF:-v10.2.4}
PREFIX=${PREFIX:-/usr/local}
QEMU_TARGETS=${QEMU_TARGETS:-x86_64 aarch64 riscv64 arm}
n=$(nproc 2>/dev/null || echo 2); JOBS=${JOBS:-$(( n / 2 > 0 ? n / 2 : 1 ))}
SUDO=${SUDO-}; [ "$(id -u)" = 0 ] || [ -n "$SUDO" ] || SUDO=sudo
[ -w "$PREFIX" ] && SUDO=

tmp=$(mktemp -d "${TMPDIR:-/tmp}/sigma-qemu.XXXXXX")
trap 'rm -rf "$tmp"' EXIT INT TERM
echo "qemu: cloning $QEMU_REF into $tmp"
git clone --depth 1 --branch "$QEMU_REF" https://gitlab.com/qemu-project/qemu.git "$tmp/qemu"

targets=""; for t in $QEMU_TARGETS; do targets="$targets${targets:+,}$t-linux-user"; done
cd "$tmp/qemu"
mkdir build && cd build
../configure --prefix="$PREFIX" --target-list="$targets" --enable-plugins \
    --disable-system --disable-docs --disable-werror --disable-install-blobs \
    --python="$(command -v python3)"
echo "qemu: building on $JOBS jobs"
make -j"$JOBS"
make -j"$JOBS" plugins 2>/dev/null || true   # contrib plugins (libhotblocks, ...)
$SUDO make install
$SUDO install -d "$PREFIX/lib/qemu-plugins"
for so in tests/tcg/plugins/*.so contrib/plugins/*.so; do
    [ -f "$so" ] && $SUDO install -m 755 "$so" "$PREFIX/lib/qemu-plugins/"
done
$SUDO install -D -m 644 /dev/stdin "$PREFIX/share/sigma-qemu/MANIFEST" <<M
qemu $QEMU_REF, targets $targets, plugins in $PREFIX/lib/qemu-plugins
built $(date -u +%Y-%m-%dT%H:%MZ) by tools/dev/build-qemu.sh
M
echo "qemu: installed $(ls "$PREFIX/lib/qemu-plugins" | wc -l) plugins to $PREFIX/lib/qemu-plugins"
echo "qemu: run e.g. qemu-x86_64 -plugin $PREFIX/lib/qemu-plugins/libinsn.so -d plugin ./prog"
