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
    aarch64|arm64) t=arm64 ;;
    riscv64)       t=rv64 ;;
    *)             t=amd64 ;;
esac
CC=${CC:-cc}
LD=${LD:-ld}
OBJCOPY=${OBJCOPY:-objcopy}
AR=${AR:-ar}
D=build/sig.d
SD=build/sigil-sigcc/$t
[ -f sigma/sigil/srcpos/srcpos.gen.s ] && [ ! -f build/sigil.stage0 ] \
    || { echo "build/sig: needs a stage 1 build/sigil (make build/sigc)" >&2; exit 1; }
rm -rf "$D"; mkdir -p "$D/cc"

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
"$CC" -c sigma/sigil/srcpos/srcpos.gen.s -o "$D/srcpos.gen.o"
# shellcheck disable=SC2086
tool sigil sigil_main $objs "$SD/srcpos/srcpos_rt.o" "$D/srcpos.gen.o"

for f in sigma/sigcc/*.c sigma/zork/c/zork.c; do
    "$CC" -std=c11 -O2 -fno-common -fno-asynchronous-unwind-tables -fno-unwind-tables -Wall -Wno-switch \
        -DSIGCC_INCLUDE_DIR="\"$(pwd)/sigma/sigcc/include\"" -Isigma/zork/c \
        -c "$f" -o "$D/cc/$(basename "$f" .c).o"
done
tool sigcc sigcc_main "$D"/cc/*.o

# the tree sig carries (sigma/sig/tools.c unpacks it)
"$CC" -O2 -Wall -o "$D/pack" tools/sig/pack.c
# shellcheck disable=SC2046
set -- $("$D/pack" "$D/tree.pack" runtime sigma/lib sigma/sigcc/include sigma/templates)
# gzip for now, inflated by std::comp::gzip in cli/sig.sig: switch both to
# zstd once std has it (xz -9e is 26% smaller than gzip -9 on this tree)
gzip -9 -n -c "$D/tree.pack" > "$D/tree.pack.gz"
"$CC" -std=c11 -O2 -fno-asynchronous-unwind-tables -fno-unwind-tables -Wall \
    -DSIG_TREE="\"$(pwd)/$D/tree.pack.gz\"" -DSIG_TREE_ID="$1" -DSIG_TREE_RAW="$2" \
    -c sigma/sig/tools.c -o "$D/tools.o"
"$AR" rcs "$D/libsigtools.a" "$D/sigil.o" "$D/sigcc.o" "$D/tools.o"

files=$(grep -v '^cli/sigc$' sigma/compiler/MODULES | sed 's|^|sigma/compiler/|; s|$|.sig|')
# shellcheck disable=SC2086
build/sigc $files sigma/compiler/cli/sig.sig --whole -L sigma/compiler/core -t "$t" -O2 \
    --libc -L "$D" -l sigtools -o build/sig.tmp
# build/sig ships without the ELF symbol tables (Sigma's panic traces use
# sigil's own __sigil_symtab); build/sig.d/sig.full keeps them, for perf
cp build/sig.tmp "$D/sig.full"
"$OBJCOPY" --strip-all build/sig.tmp
mv -f build/sig.tmp build/sig
