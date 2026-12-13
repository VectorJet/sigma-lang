#!/bin/sh
# tools/release/package.sh VERSION ARCH... — release archives, one per arch
# (amd64, arm64, rv64), in build/release/:
#
#   sigma-VERSION-linux-ARCH/
#     bin/sig                        the whole toolchain in one file
#     lib/libsig/ARCH/               prebuilt std (libsig.a, libsig.so, iface)
#     share/sigma/reference/         the reference site and playground
#                                    (`sig doc serve` finds it here)
#     LICENSE  THIRD_PARTY_NOTICES.md  licenses/  README.md
#
# Needs a built tree (make), the site (node tools/reference/site.mjs --run)
# and, for each arch but the host's, its cross gcc/binutils.
set -e
cd "$(dirname "$0")/../.."
[ $# -ge 2 ] || { echo "usage: $0 VERSION ARCH..." >&2; exit 2; }
ver=$1; shift
case "$(uname -m)" in
    aarch64|arm64) host=arm64 ;;
    riscv64)       host=rv64 ;;
    *)             host=amd64 ;;
esac
[ -f build/reference/site/index.html ] || { echo "$0: no build/reference/site (node tools/reference/site.mjs --run)" >&2; exit 1; }
mkdir -p build/release
LIBSIG_FLAGS="--name sig $(sed -n 's/^\(only\|exclude\) \(.*\)/--\1 \2/p' sigma/lib/LIBSIG)"

for arch in "$@"; do
    name=sigma-$ver-linux-$arch
    out=build/release/$name
    rm -rf "$out"; mkdir -p "$out/bin" "$out/lib/libsig" "$out/share/sigma"
    if [ "$arch" = "$host" ]; then
        sig=build/sig
    else
        sig=build/sig-$arch
        [ -x "$sig" ] || SIG_TARGET=$arch sh tools/sig/link.sh
    fi
    install -m 755 "$sig" "$out/bin/sig"
    cache=$(mktemp -d)
    # shellcheck disable=SC2086
    SIGMA_CACHE="$cache" build/sigc build lib sigma/lib -o "$out/lib/libsig/$arch" \
        -t "$arch" -O2 --dynamic --no-receipt $LIBSIG_FLAGS --source-base sigma/lib=../../sigma/lib/ >/dev/null
    rm -rf "$cache" "$out/lib/libsig/$arch/tools.id"
    cp -r build/reference/site "$out/share/sigma/reference"
    cp -r LICENSE THIRD_PARTY_NOTICES.md licenses README.md "$out/"
    tar -C build/release -czf "build/release/$name.tar.gz" "$name"
    rm -rf "$out"
    echo "release: build/release/$name.tar.gz"
done
(cd build/release && sha256sum sigma-"$ver"-*.tar.gz > SHA256SUMS)
