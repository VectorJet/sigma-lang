#!/usr/bin/env bash
# SUPERSEDED by tools/bootstrap_gate.py: this tool gated the @asm-port phase
# (byte-identical build/sigc). The Sigma rewrite is gated on identical
# *output* instead; the asm seed now lives in seed/ (see build.sh).
#
# bootstrap_check.sh — reference bookkeeping for the sigc bootstrap chain.
#
# The bootstrap replaces each sigma/*.s with a Sigma module (sigc/*.sig) and
# requires that after every step the rebuilt build/sigc is byte-identical to
# the previous one (see the bootstrap plan). This tool records the reference
# state (`init`), checks a candidate module .o assembled from a .sig port
# (`verify <module> <candidate.o>`), and diff-checks the live build against
# the reference (`status`).
#
# Usage:
#   tools/bootstrap_check.sh init
#       Run build.sh, then record sha256 of build/sigc and each
#       build/objects/*.o into build/bootstrap_ref/ (manifest + <name>.sha256
#       + a copy of each .o).
#   tools/bootstrap_check.sh verify <module> <candidate.o>
#       ld-visible-bytes gate: cmp every section of the candidate .o against
#       the reference copy EXCEPT the ones ld rebuilds or discards when
#       producing build/sigc — the input-side .symtab/.strtab/.shstrtab and
#       the .rela.* sections (whose only differences for ported modules are
#       internal symbol-index shifts). Then relink the candidate with the
#       reference .o's of the other modules (fixed build.sh link order) into
#       a temp dir and compare the resulting binary against the reference
#       build/sigc hash (the authoritative gate: full-binary byte identity).
#   tools/bootstrap_check.sh status
#       Recompute current artifact hashes against the reference; print
#       PASS/FAIL per artifact (the only chatty command). Module .o's use
#       the same ld-visible-bytes comparison as verify; build/sigc must be
#       byte-identical.
#
# Exit code 0 = all checks pass, 1 = any mismatch, 2 = usage error.
set -u

REF=build/bootstrap_ref
# Fixed link order, copied from build.sh (do not reorder: the bootstrap
# plan links this exact sequence at every milestone).
MODULES="main lexer parser semantic codegen zork_error_handlers toml test_mode"
LD=x86_64-linux-gnu-ld

usage() {
    echo "usage: $0 {init | status | verify <module> <candidate.o>}"
    exit 2
}

# obj_ld_visible_equal <ref.o> <cand.o> -> 0 if every section both objects
# have (except ld-rebuilt/discarded ones) is byte-identical.
# Differences there are invisible to the final link: ld resolves references
# by name and rebuilds/discards these input-side structures.
OBJ_SKIP='(^\.symtab$)|(^\.strtab$)|(^\.shstrtab$)|(^\.rela\.)'
obj_ld_visible_equal() {
    local r=$1 c=$2 T s
    T=$(mktemp -d) || return 2
    # section-name union (readelf column 2), one per line
    { readelf -SW "$r"; readelf -SW "$c"; } \
        | sed -n 's/^ *\[ *[0-9]*\] \([^ ]*\).*/\1/p' | sort -u \
        | while read -r s; do
            echo "$s" | grep -Eq "$OBJ_SKIP" && continue
            [ -n "$s" ] || continue
            objcopy=x86_64-linux-gnu-objcopy
            $objcopy -O binary --only-section="$s" "$r" "$T/$(basename "$r").$s.bin" 2>/dev/null
            $objcopy -O binary --only-section="$s" "$c" "$T/$(basename "$c").$s.bin" 2>/dev/null
            if ! cmp -s "$T/$(basename "$r").$s.bin" "$T/$(basename "$c").$s.bin"; then
                echo "section '$s' bytes differ"
            fi
          done > "$T/report"
    local rc=0
    if [ -s "$T/report" ]; then
        sed "s/^/    /" "$T/report" >&2
        rc=1
    fi
    rm -rf "$T"
    return $rc
}

# ref_hash <name> -> prints the sha256 recorded in the manifest
ref_hash() {
    awk -v m="$1" '$1 == m { print $2 }' "$REF/manifest"
}

cmd_init() {
    # build.sh prints its own progress lines; keep them (repo style), and
    # let its errors surface.
    bash build.sh || { echo "bootstrap_check: build.sh failed" >&2; exit 1; }
    mkdir -p "$REF"
    : > "$REF/manifest"
    record() { # name path
        local h
        h=$(sha256sum "$2" | awk '{print $1}')
        printf '%s %s\n' "$1" "$h" >> "$REF/manifest"
        printf '%s\n' "$h" > "$REF/$1.sha256"
    }
    record sigc build/sigc
    for m in $MODULES; do
        record "$m" "build/objects/$m.o"
        cp "build/objects/$m.o" "$REF/$m.o"
    done
    echo "bootstrap_ref initialized: $(grep -c . "$REF/manifest") artifacts in $REF/"
}

cmd_status() {
    [ -f "$REF/manifest" ] || {
        echo "bootstrap_check: no reference — run '$0 init' first" >&2
        exit 1
    }
    mism=0
    while read -r name want; do
        [ -n "$name" ] || continue
        if [ "$name" = sigc ]; then
            f=build/sigc
            got=$(sha256sum "$f" 2>/dev/null | awk '{print $1}')
            if [ "$got" = "$want" ]; then
                echo "PASS $name"
            else
                echo "FAIL $name (expected $want, got ${got:-missing})"
                mism=$((mism+1))
            fi
        else
            f="build/objects/$name.o"
            if [ ! -f "$f" ]; then
                echo "FAIL $name (missing)"
                mism=$((mism+1))
            elif obj_ld_visible_equal "$REF/$name.o" "$f"; then
                echo "PASS $name"
            else
                echo "FAIL $name (ld-visible section bytes differ from reference)"
                mism=$((mism+1))
            fi
        fi
    done < "$REF/manifest"
    [ "$mism" = 0 ]
}

cmd_verify() {
    [ $# = 2 ] || usage
    mod=$1; cand=$2
    [ -f "$REF/manifest" ] || {
        echo "bootstrap_check: no reference — run '$0 init' first" >&2
        exit 1
    }
    [ -f "build/objects/$mod.o" ] || { echo "bootstrap_check: unknown module '$mod'" >&2; exit 2; }
    [ -f "$cand" ] || { echo "bootstrap_check: candidate '$cand' not found" >&2; exit 1; }

    # 1) ld-visible-bytes gate: candidate's byte-bearing sections must equal
    #    the reference's (assembled from the handwritten .s). Only the
    #    input-side tables ld rebuilds/discards may differ (sym-index shifts
    #    from the .sig port). The final-binary gate below is authoritative.
    if ! obj_ld_visible_equal "$REF/$mod.o" "$cand"; then
        echo "VERIFY $mod: FAILED ld-visible object bytes differ from reference" >&2
        exit 1
    fi

    # 2) Final-binary gate: relink the candidate with the other reference
    #    objects in the fixed link order and compare against build/sigc.
    T=build/.bootstrap_tmp
    rm -rf "$T"
    mkdir -p "$T"
    for m in $MODULES; do
        cp "$REF/$m.o" "$T/$m.o"
    done
    cp "$cand" "$T/$mod.o"
    objs=
    for m in $MODULES; do
        objs="$objs $T/$m.o"
    done
    # shellcheck disable=SC2086
    if ! "$LD" $objs -o "$T/sigc" 2>&1; then
        echo "VERIFY $mod: FAILED link error (object bytes were equal)" >&2
        rm -rf "$T"
        exit 1
    fi
    got_bin=$(sha256sum "$T/sigc" | awk '{print $1}')
    want_bin=$(ref_hash sigc)
    rm -rf "$T"
    if [ "$got_bin" != "$want_bin" ]; then
        echo "VERIFY $mod: FAILED binary link differs (ref $want_bin, got $got_bin)" >&2
        exit 1
    fi
    echo "VERIFY $mod: OK"
}

[ $# -ge 1 ] || usage
case $1 in
    init)   cmd_init ;;
    status) cmd_status ;;
    verify) shift; cmd_verify "$@" ;;
    *) usage ;;
esac
