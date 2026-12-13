#!/bin/bash
# Staged bootstrap build of sigc.
#
# The compiler's five modules each come from one of two places:
#   seed/<m>.sig  — the frozen assembly seed (top-level @asm ops; never edited)
#   sigc/<m>.sig — the Sigma rewrite of that module, once it exists
# A module uses sigc/<m>.sig when present, else seed/<m>.sig.
#
# Stages:
#   stage0  build/seed/sigc — seed/ only, emitted by tools/sig_seed.c (no
#           sigc needed), so a fresh tree always has a compiler.
#   stage1  build/stage1/sigc — stage0 compiles the ported sigc/ modules.
#   stage2  build/sigc — stage1 compiles the same modules again.
# The ported modules' stage1 and stage2 .s must be identical (the per-step
# fixed point); the build fails otherwise.
set -u
mkdir -p build/objects build/seed build/stage1 build/stage2 build/tools
. ../../tools/compiler-tools/x86tools.sh

MODULES="main lexer parser semantic codegen"

# The two tools that run before any compiler exists are C, built with the
# host compiler: the seed emitter and the zork_ids.inc generator.
HOSTCC=${HOSTCC:-cc}
for t in sig_seed gen_zork_ids; do
    $HOSTCC -O2 -o build/tools/$t tools/$t.c || exit 1
done

# Generate the NASM error-kind equ block from the consolidated header
# (single source of truth: zork_error_handlers.h). Must run BEFORE any
# module is assembled — they %include zork_ids.inc.
build/tools/gen_zork_ids sigc/zork_error_handlers.h sigc/zork_ids.inc || exit 1

# -O1 (not the -O0 default): -O0 does pathological multi-pass relaxation
# on the ~2,000 forward branch references sigc's sources emit, costing
# ~1.1s vs ~0.33s. -O1 only shortens branches; -g debug info is unaffected.
asm() { nasm -O1 -f elf64 -g -I sigc/ "$1" -o "$2"; }

# C helpers, shared by every stage.
# Zork Protocol error reporter (single consolidated module)
$X86_CC -O0 -c -nostdlib -fPIC \
    -o build/objects/zork_error_handlers.o sigc/zork_error_handlers.c || exit 1
# SIGMA.toml configuration reader (minimal TOML subset)
$X86_CC -O0 -c -nostdlib -fPIC \
    -o build/objects/toml.o sigc/toml.c || exit 1
# `sigc test` batch-compile driver (parallel fork workers)
$X86_CC -O0 -c -nostdlib -fPIC \
    -o build/objects/test_mode.o sigc/test_mode.c || exit 1

# link <stage dir> — fixed link order (bootstrap_check.sh relies on it)
link() {
    $X86_LD \
        $1/main.o $1/lexer.o $1/parser.o $1/semantic.o $1/codegen.o \
        build/objects/zork_error_handlers.o \
        build/objects/toml.o \
        build/objects/test_mode.o \
        -o $1/sigc
}

# ── stage0: the frozen seed ────────────────────────────────────────────
for m in $MODULES; do
    build/tools/sig_seed seed/$m.sig build/seed/$m.s || exit 1
    asm build/seed/$m.s build/seed/$m.o || exit 1
done
link build/seed || exit 1

# The build-time peephole (tools/peephole.sig, one self-contained module):
# stage0 compiles it, and the result is run over its own assembly once, so
# the tool itself runs the trimmed code. Used by the stages below and by the
# Sigma frontend's build.
build/seed/sigc tools/peephole.sig -o build/tools/peephole.s --object > /dev/null || {
    echo "tools/peephole.sig failed to compile" >&2; exit 1; }
asm build/tools/peephole.s build/tools/peephole0.o || exit 1
$X86_LD build/tools/peephole0.o -o build/tools/peephole0 || exit 1
build/tools/peephole0 build/tools/peephole.s build/tools/peephole.opt.s || exit 1
asm build/tools/peephole.opt.s build/tools/peephole.o || exit 1
$X86_LD build/tools/peephole.o -o build/tools/peephole || exit 1

# stage <compiler> <stage dir> — compile the ported modules with <compiler>;
# unported modules reuse the seed object.
ported=""
for m in $MODULES; do
    [ -f sigc/$m.sig ] && ported="$ported $m"
done
stage() {
    for m in $MODULES; do
        if [ -f sigc/$m.sig ]; then
            "$1" sigc/$m.sig -o $2/$m.s --object > /dev/null || {
                echo "$2: sigc/$m.sig failed to compile" >&2; exit 1; }
            # build-time peephole (tools/peephole.sig): trims the seed
            # codegen's push/pop traffic; the fixed-point check below still
            # compares sigc's raw .s
            build/tools/peephole $2/$m.s $2/$m.opt.s || exit 1
            asm $2/$m.opt.s $2/$m.o || exit 1
            # sigc exports every func and every local's var_ slot; keep only
            # the module's interface global so modules cannot collide.
            $X86_OBJCOPY --keep-global-symbols=sigc/$m.exports \
                $2/$m.o || exit 1
        else
            cp build/seed/$m.o $2/$m.o
        fi
    done
    link $2 || exit 1
}

stage build/seed/sigc build/stage1
stage build/stage1/sigc build/stage2
for m in $ported; do
    cmp -s build/stage1/$m.s build/stage2/$m.s || {
        echo "fixed point broken: build/stage{1,2}/$m.s differ" >&2; exit 1; }
done

cp build/stage2/*.o build/objects/
cp build/stage2/sigc build/sigc
echo "Built! (ported:${ported:- none})"
