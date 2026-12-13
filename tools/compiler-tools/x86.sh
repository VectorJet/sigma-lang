#!/bin/sh
# x86.sh <cc|ld|objcopy> ARGS... — run the host's x86-64 tool (x86tools.sh
# picks it), for build.sig's steps that rebuild the nasm-seeded stage 0
tool=$1; shift
. "$(dirname "$0")/x86tools.sh"
case $tool in
cc) exec $X86_CC "$@" ;;
ld) exec $X86_LD "$@" ;;
objcopy) exec $X86_OBJCOPY "$@" ;;
*) echo "x86.sh: unknown tool $tool" >&2; exit 2 ;;
esac
