#!/bin/sh
# stage1.sh MODULE.sig... — stage 1 of the compiler bootstrap: build/sigc0
# (the frozen compiler) compiles the current one into build/fe/sigc, for the
# host. On arm64/rv64 only build/sigc0 runs under qemu; install_sigc.sh's
# stage 2 then runs natively. Used by sigc0.sh and the root build.sig.
case "$(uname -m)" in
    aarch64|arm64) t=arm64 ;;
    riscv64)       t=rv64 ;;
    *)             t=amd64 ;;
esac
# The frozen seed has a cycle-tolerant loader but no SCC-aware separate-
# compilation scheduler. Compile this one transitional frontend as a whole;
# the resulting live compiler owns SCC scheduling and restores normal
# per-component parallel builds.
exec build/sigc0 "$@" --whole -L sigma/compiler/core -t $t -O1 -o build/fe/sigc
