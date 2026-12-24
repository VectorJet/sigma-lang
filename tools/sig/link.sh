#!/bin/sh
# tools/sig/link.sh — build/sig, the single-binary toolchain (tools/sig/link.sh):
# sigc's modules with cli/sig.sig as the root, sigil and sigcc linked into
# the image. Run by `make build/sig` after build/sigc and a stage 1
# build/sigil exist.
#
# Each tool becomes one relocatable object (ld -r) whose only global is its
# main, renamed sigil_main / sigcc_main: the tools' own names (and the Zork C
# side both carry) cannot clash with sigc's or each other's. sigil's objects
# are the ones build/sigil links (sigcc-built, sigma/sigil/sigcc.mk); sigcc's
# are the host C compiler's, as build/sigcc's are.
set -e
cd "$(dirname "$0")/../.."
case "$(uname -m)" in
    aarch64|arm64) host=arm64 ;;
    riscv64)       host=rv64 ;;
    *)             host=amd64 ;;
esac
# SIG_TARGET=arm64|amd64|rv64 cross-builds sig (output: SIG_OUT, default
# build/sig-$SIG_TARGET); the cross binutils/gcc come from the triple.
t=${SIG_TARGET:-$host}
OUT=build/sig
if [ "$t" != "$host" ]; then
    case "$t" in
        arm64) triple=aarch64-linux-gnu; qt=arm64 ;;
        amd64) triple=x86_64-linux-gnu;  qt=amd64_sysv ;;
        rv64)  triple=riscv64-linux-gnu; qt=rv64 ;;
        *) echo "build/sig: unknown SIG_TARGET $t" >&2; exit 1 ;;
    esac
    CC=${CC:-$triple-gcc} LD=${LD:-$triple-ld} OBJCOPY=${OBJCOPY:-$triple-objcopy} AR=${AR:-$triple-ar}
    OUT=${SIG_OUT:-build/sig-$t}
fi
CC=${CC:-cc}
HOSTCC=${HOSTCC:-cc}
LD=${LD:-ld}
OBJCOPY=${OBJCOPY:-objcopy}
AR=${AR:-ar}
D=build/sig.d${SIG_TARGET:+-$t}
SD=build/sigil-sigcc/$t
[ -f sigma/sigil/srcpos/srcpos.gen.s ] && [ ! -f build/sigil.stage0 ] \
    || { echo "build/sig: needs a stage 1 build/sigil (make build/sigc)" >&2; exit 1; }
command -v zstd > /dev/null \
    || { echo "build/sig: needs the zstd tool, to pack the tree sig carries (make install-deps)" >&2; exit 1; }
rm -rf "$D"; mkdir -p "$D/cc"
SRCPOS_S=sigma/sigil/srcpos/srcpos.gen.s
if [ "$t" != "$host" ]; then
    # sigil's objects for the target (sigcc, as build/sigil's for the host)
    # shellcheck disable=SC2046
    MAKEFLAGS= make --no-print-directory -s -f sigma/sigil/sigcc.mk TARGET="$t" \
        HOST_SIGIL=sigma/sigil/qbe-sigma STAGE=1 "$SD/srcpos/srcpos_rt.o" \
        $(MAKEFLAGS= make --no-print-directory -s -C sigma/sigil objs 2>/dev/null | tr -s ' ' '\n' \
            | grep '\.o$' | sed "s|^\.\./zork/c/|zork/|; s|^|$SD/|")
    SRCPOS_S=$D/srcpos.gen.s
    sigma/sigil/qbe -t "$qt" sigma/sigil/srcpos/srcpos.gen.sigil > "$SRCPOS_S"
fi

# tool OUT MAIN OBJ...: one object exporting MAIN only
tool() {
    out=$1 sym=$2; shift 2
    "$LD" -r -o "$D/$out.r.o" "$@"
    "$OBJCOPY" --redefine-sym main="$sym" "$D/$out.r.o" "$D/$out.m.o"
    "$OBJCOPY" --keep-global-symbol="$sym" "$D/$out.m.o" "$D/$out.o"
    rm -f "$D/$out.r.o" "$D/$out.m.o"
}

objs=$(MAKEFLAGS= make --no-print-directory -s -C sigma/sigil objs 2>/dev/null | tr -s ' ' '\n' \
    | grep '\.o$' | sed "s|^\.\./zork/c/|zork/|; s|^|$SD/|")
"$CC" -c "$SRCPOS_S" -o "$D/srcpos.gen.o"
# shellcheck disable=SC2086
tool sigil sigil_main $objs "$SD/srcpos/srcpos_rt.o" "$D/srcpos.gen.o"

for f in sigma/sigcc/*.c sigma/zork/c/zork.c; do
    "$CC" -std=c11 -O2 -fno-common -fno-asynchronous-unwind-tables -fno-unwind-tables -Wall -Wno-switch \
        -DSIGCC_INCLUDE_DIR="\"$(pwd)/sigma/sigcc/include\"" -Isigma/zork/c \
        -c "$f" -o "$D/cc/$(basename "$f" .c).o"
done
tool sigcc sigcc_main "$D"/cc/*.o

# the tree sig carries (sigma/sig/tools.c unpacks it)
"$HOSTCC" -O2 -Wall -o "$D/pack" tools/sig/pack.c
# shellcheck disable=SC2046
set -- $("$D/pack" "$D/tree.pack" runtime sigma/lib sigma/sigcc/include sigma/templates)
# unpacked by std::comp::zstd in cli/sig.sig (22% smaller than gzip -9 on this
# tree; xz saves 5% more, but takes four times as long to unpack)
zstd -q -19 --long --single-thread -f "$D/tree.pack" -o "$D/tree.pack.zst"
"$CC" -std=c11 -O2 -fno-asynchronous-unwind-tables -fno-unwind-tables -Wall \
    -DSIG_TREE="\"$(pwd)/$D/tree.pack.zst\"" -DSIG_TREE_ID="$1" -DSIG_TREE_RAW="$2" \
    -c sigma/sig/tools.c -o "$D/tools.o"
"$AR" rcs "$D/libsigtools.a" "$D/sigil.o" "$D/sigcc.o" "$D/tools.o"

files=$(grep -v '^cli/sigc$' sigma/compiler/MODULES | sed 's|^|sigma/compiler/|; s|$|.sig|')
# shellcheck disable=SC2086
build/sigc $files sigma/compiler/cli/sig.sig --whole -L sigma/compiler/core -t "$t" -O2 \
    --libc -L "$D" -l sigtools -o "$OUT.tmp"
# build/sig ships without the ELF symbol tables (Sigma's panic traces use
# sigil's own __sigil_symtab); build/sig.d/sig.full keeps them, for perf
cp "$OUT.tmp" "$D/sig.full"
"$OBJCOPY" --strip-all "$OUT.tmp"
mv -f "$OUT.tmp" "$OUT"
