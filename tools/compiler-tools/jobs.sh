#!/bin/sh
# tools/compiler-tools/jobs.sh — the Makefile's default -j: the CPUs, but no
# more jobs than fit the memory cgroup's limit at SIGMA_JOB_MB (24) each (a
# 64 MB container: 2; gcc's cc1 on sigil's larger files holds ~18 MB, and
# eight of them only thrash). No limit: the CPUs.
n=$(nproc 2>/dev/null || echo 4)
mb=${SIGMA_JOB_MB:-24}
lim=
if l=$(grep -E '^[0-9]+:([^:]*,)?memory(,[^:]*)?:' /proc/self/cgroup 2>/dev/null | head -1) && [ -n "$l" ]; then
    rel=${l##*:}
    mnt=$(awk '$3 == "cgroup" && $4 ~ /(^|,)memory(,|$)/ {print $2; exit}' /proc/mounts)
    [ -n "$mnt" ] && [ -r "$mnt$rel/memory.limit_in_bytes" ] && lim=$(cat "$mnt$rel/memory.limit_in_bytes")
elif l=$(grep -E '^0::' /proc/self/cgroup 2>/dev/null) && [ -r "/sys/fs/cgroup${l#0::}/memory.max" ]; then
    lim=$(cat "/sys/fs/cgroup${l#0::}/memory.max")
fi
case $lim in
''|max) ;;
*) if [ "$lim" -lt 1099511627776 ] 2>/dev/null; then
       m=$((lim / 1048576 / mb)); [ $m -lt 1 ] && m=1; [ $m -lt $n ] && n=$m
   fi ;;
esac
echo $n
