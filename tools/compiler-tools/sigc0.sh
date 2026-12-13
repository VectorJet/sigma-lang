#!/bin/sh
# tools/compiler-tools/sigc0.sh — build the Sigma frontend (book 32.4: sigma/compiler/production/*.sig
# -> build/sigc) from nothing but the bootstrap compiler, in two stages:
#   stage 0: the frozen compiler (bootstrap/frozen/production, seed dialect)
#            is built by the bootstrap compiler into build/sigc0;
#   stage 1: build/sigc0 compiles sigma/compiler/production (current Sigma)
#            into build/sigc.
#
# This is the path for a tree with no build/sigc yet (`sh tools/compiler-tools/sigc0.sh`). Once one
# exists, the root build.sig rebuilds the compiler (`build/sigc --build sigc`)
# with the same steps, cached and in parallel.
#
# The stage 0 modules (bootstrap/frozen/production/MODULES, in link order) are Sigma in
# the seed's dialect, compiled by bootstrap/legacy/build/sigc in module-object mode:
#   1. tools/compiler-tools/feprep.sig writes build/fe/<m>.sig (the module with the externs
#      it calls and defs.sig's constants inlined) and build/fe/<m>.keep;
#   2. the bootstrap compiler emits build/fe/<m>.s;
#   3. bootstrap/legacy/tools/peephole.sig trims it (build/fe/<m>.opt.s). The default
#      (full) also drops the seed's explicit null check before every access:
#      a null access then faults on the unmapped low pages, and rt.sig's
#      SIGSEGV handler prints the same "Null pointer dereference" and exit
#      status 1. PEEPHOLE=exact keeps the checks, PEEPHOLE=off skips the pass;
#   4. nasm assembles it, and objcopy keeps only the names in <m>.keep global;
#   5. ld links the objects into build/sigc.
#
# Usage: tools/compiler-tools/sigc0.sh        (from the repository root)
set -u

BOOT=${SIGC_BOOT:-bootstrap/legacy/build/sigc}
PEEP=bootstrap/legacy/build/tools/peephole
. tools/compiler-tools/x86tools.sh
PEEPHOLE=${PEEPHOLE:-full}
OUT=build/fe
mkdir -p $OUT build/tools

fail() { echo "FAILED: $*" >&2; exit 1; }

# the bootstrap compiler chatters on success; only real diagnostics count
boot() {
    log=$("$BOOT" "$@" 2>&1)
    rc=$?
    errs=$(printf '%s\n' "$log" | grep -v '^Generating Code' | grep -v '^AST successfully dumped')
    if [ $rc -ne 0 ] || printf '%s\n' "$errs" | grep -q error; then
        printf '%s\n' "$errs" >&2
        fail "$BOOT $*"
    fi
}

# peep <in.s> <out.s>
peep() {
    case $PEEPHOLE in
        off) cp "$1" "$2" ;;
        exact) $PEEP "$1" "$2" --keep-null-checks || fail "peephole $1" ;;
        *) $PEEP "$1" "$2" || fail "peephole $1" ;;
    esac
}

# the prep tool: one self-contained module
boot tools/compiler-tools/feprep.sig -o build/tools/feprep.s --object
$PEEP build/tools/feprep.s build/tools/feprep.opt.s || fail "peephole feprep"
nasm -f elf64 -O1 build/tools/feprep.opt.s -o build/tools/feprep.o || fail nasm feprep
$X86_LD build/tools/feprep.o -o build/tools/feprep || fail ld feprep

MODULES=$(cat bootstrap/frozen/production/MODULES)
build/tools/feprep bootstrap/frozen/production $OUT $MODULES || exit 1

# one module per job, nproc at a time (each is independent until the link)
one() {
    m=$1
    boot $OUT/$m.sig -o $OUT/$m.s --object
    peep $OUT/$m.s $OUT/$m.opt.s
    nasm -f elf64 -O1 $OUT/$m.opt.s -o $OUT/$m.o || fail "nasm $m"
    $X86_OBJCOPY --keep-global-symbols=$OUT/$m.keep $OUT/$m.o || fail "objcopy $m"
}
J=$(nproc 2>/dev/null || echo 4)
objs="" n=0 pids=""
for m in $MODULES; do
    one $m &
    pids="$pids $!"
    objs="$objs $OUT/$m.o"
    n=$((n + 1))
    if [ $((n % J)) -eq 0 ]; then
        for p in $pids; do wait $p || exit 1; done; pids=""
    fi
done
for p in $pids; do wait $p || exit 1; done
$X86_LD $objs -o build/sigc0 || fail ld
echo "built build/sigc0 ($n modules)"

# stage 1: the current-Sigma compiler, compiled by stage 0 (which finds
# build/sigil beside itself, so both live in build/)
P=sigma/compiler
files=""
for m in $(cat $P/MODULES); do files="$files $P/$m.sig"; done
sh tools/compiler-tools/stage1.sh $files || fail "stage 1"
# install_sigc.sh recompiles it for the host on arm64/rv64 (stage 2), so
# build/sigc never runs under qemu there
sh tools/compiler-tools/install_sigc.sh || fail "install build/sigc"
echo "built build/sigc ($(file -b build/sigc | cut -d, -f2 | sed 's/^ //'))"
