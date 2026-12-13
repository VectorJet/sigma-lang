#!/bin/sh
# toolchain.sh [OUT.tsv] — baseline for the single-binary toolchain work:
# typical sigc / sigcc / sigil runs, pinned to the fast cores (4-7), each
# run N times (BENCH_N, default 5). Prints per workload the median of user
# instructions (children included), task-clock ms, wall ms and max RSS KB.
# Compare two runs with: paste a.tsv b.tsv.
set -e
cd "$(dirname "$0")/../.."
N=${BENCH_N:-5}
CPUS=${BENCH_CPUS:-4-7}
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
SIGC=${BENCH_SIGC:-build/sigc}
SIGCC=${BENCH_SIGCC:-build/sigcc}
SIGIL=${BENCH_SIGIL:-build/sigil}
case "$(uname -m)" in aarch64|arm64) A=arm64 ;; riscv64) A=rv64 ;; *) A=amd64 ;; esac
"$SIGC" examples/basics/billion.sig -S -o "$T/billion.sigil" >/dev/null

run() { # name cmd...
    name=$1; shift
    "$@" >/dev/null 2>&1 || { echo "$name: failed: $*" >&2; return 1; }   # warm caches
    i=0; : > "$T/r"
    while [ $i -lt "$N" ]; do
        perf stat -x, -e instructions:u,task-clock -o "$T/p" -- \
            /usr/bin/time -f '%e %M' -o "$T/t" taskset -c "$CPUS" "$@" >/dev/null 2>&1
        ins=$(awk -F, '/instructions/{print $1}' "$T/p")
        clk=$(awk -F, '/task-clock/{printf "%d", $1}' "$T/p")
        read -r wall rss < "$T/t"
        echo "$ins $clk $(awk "BEGIN{printf \"%d\", $wall*1000}") $rss" >> "$T/r"
        i=$((i+1))
    done
    med() { cut -d' ' -f"$1" "$T/r" | sort -n | awk '{a[NR]=$1} END{print a[int((NR+1)/2)]}'; }
    printf '%-14s %14s %8s %8s %8s\n' "$name" "$(med 1)" "$(med 2)" "$(med 3)" "$(med 4)"
}
printf '%-14s %14s %8s %8s %8s\n' workload insns task_ms wall_ms rss_kb
run sigc-hello  "$SIGC" examples/basics/billion.sig -o "$T/b"
run sigc-cheader "$SIGC" examples/c-interop/cincl.sig -o "$T/c"
run sigcc-c     "$SIGCC" -c -O2 --sigil-target=$A -D_POSIX_C_SOURCE=200809L sigma/sigil/emit.c -o "$T/e.o"
run sigil-only  "$SIGIL" -t $A "$T/billion.sigil"
run sigc-sigld  env SIGLD=none "$SIGC" sigma/sigld/main.sig -t $A -O1 -o "$T/ld"
# cold: a fresh module cache each run, so every std module goes through sigil
cold() { echo "rm -rf '$T/cc' && SIGMA_CACHE='$T/cc' exec $*"; }
run cold-hello   sh -c "$(cold "$SIGC" examples/basics/billion.sig -o "$T/b")"
run cold-cheader sh -c "$(cold "$SIGC" examples/c-interop/cincl.sig -o "$T/c")"
run cold-sigld   sh -c "$(cold env SIGLD=none "$SIGC" sigma/sigld/main.sig -t $A -O1 -o "$T/ld")"
ls -l "$SIGC" "$SIGCC" "$SIGIL" build/sigld | awk '{s+=$5; printf "size %-12s %d\n", $9, $5} END{printf "size total        %d\n", s}'
