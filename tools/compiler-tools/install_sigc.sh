#!/bin/sh
# Installs the freshly built stage-1 compiler (build/fe/sigc, built for the host)
# as build/sigc. Recompile it for every supported host architecture (self-hosting
# stage 2) before using it for tests and tools. This is essential on amd64 too:
# stage 1 is produced by the frozen seed compiler, and its interpreter differs
# from the current compiler. On non-amd64 hosts stage 2 also avoids running the
# amd64 binary under qemu for every compile. Build stage 2 at -O2.
set -e

case "$(uname -m)" in
    x86_64|amd64) target=amd64 ;;
    aarch64|arm64) target=arm64 ;;
    riscv64)       target=rv64 ;;
    *)             target= ;;
esac

# Atomic install: copy to a private temp name, then rename over build/sigc.
# Suites running in parallel exec build/sigc; an in-place cp would hand them
# a truncated, non-executable file. Temp names carry the pid so two
# concurrent installs never share a file.
tmp=build/.sigc.$$
stage1=build/sigc-stage1.$$
trap 'rm -f "$tmp" "$stage1" build/fe/sigc.native.$$' EXIT
install_from() { cp "$1" "$tmp" && chmod +x "$tmp" && mv -f "$tmp" build/sigc; }

if [ -z "$target" ]; then
    install_from build/fe/sigc
    exit 0
fi

# the compiler finds std/ and sigil relative to its own location (build/)
cp build/fe/sigc "$stage1"
files=$(sed 's|^|sigma/compiler/|; s|$|.sig|' sigma/compiler/MODULES)
# shellcheck disable=SC2086
# The compiler source graph includes its own CLI root in an import SCC.
# The frozen seed and the stage-1 compiler both lack a root-aware SCC unit
# bootstrap, so build this one self-hosting image as a whole. The installed
# compiler uses normal SCC units for subsequent builds.
# SIGMA_LINK_CTX=0: with no previous link, sigc guesses a small arm64 image,
# the compiler outgrows adr's reach, and every module is compiled twice.
if SIGMA_LINK_CTX=0 "$stage1" $files --whole -L sigma/compiler/core -t "$target" -O2 -o build/fe/sigc.native.$$; then
    install_from build/fe/sigc.native.$$
else
    echo "install_sigc: native $target stage 2 failed; keeping the stage 1 compiler" >&2
    install_from build/fe/sigc
fi
