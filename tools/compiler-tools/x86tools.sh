# Sourced by the bootstrap scripts (bootstrap/legacy/build.sh,
# tools/compiler-tools/sigc0.sh): the x86-64 tools the nasm seed needs,
# found on any host instead of hardcoding Debian's cross names.
#   X86_CC       compiles the seed's C helpers to x86-64 objects
#   X86_LD       links x86-64 ELF executables
#   X86_OBJCOPY  trims x86-64 object symbol tables
# Each may be set in the environment; otherwise the first that exists of
# the GNU/musl cross names, the native tool (on an x86_64 host), then LLVM
# (clang --target, ld.lld, llvm-objcopy, all multi-target).

_x86_pick() {   # _x86_pick <tool> <llvm fallback...>
    for p in x86_64-linux-gnu x86_64-linux-musl x86_64-alpine-linux-musl x86_64-pc-linux-gnu; do
        command -v "$p-$1" >/dev/null 2>&1 && { echo "$p-$1"; return; }
    done
    case $(uname -m) in x86_64|amd64)
        command -v "$1" >/dev/null 2>&1 && { echo "$1"; return; } ;;
    esac
    shift
    for f in "$@"; do
        command -v "${f%% *}" >/dev/null 2>&1 && { echo "$f"; return; }
    done
}

X86_CC=${X86_CC:-$(_x86_pick gcc "clang --target=x86_64-linux-gnu")}
X86_LD=${X86_LD:-$(_x86_pick ld ld.lld "ld.lld-19" "ld.lld-18")}
X86_OBJCOPY=${X86_OBJCOPY:-$(_x86_pick objcopy llvm-objcopy)}

for _v in X86_CC X86_LD X86_OBJCOPY; do
    eval "_t=\$$_v"
    if [ -z "$_t" ]; then
        echo "bootstrap: no x86-64 ${_v#X86_} found (set $_v; install an x86_64 cross toolchain or clang+lld+llvm-objcopy; see make install-deps)" >&2
        exit 1
    fi
done
unset _v _t
