#!/usr/bin/env bash
# gates.sh [--side T]... LABEL JOBS TASK... — run task scripts in parallel, quietly.
#
# TASK names a SigScript: tools/tasks/TASK.sigs, or for sigil-X,
# tools/tasks/sigil/X.sigs; each runs as `build/sigc run <script>`.
#
# --side T runs T from the start beside the others, outside the JOBS limit
# (ci: the bootstrap suite beside the serial Sigma suites).
#
# A target's output goes to build/gates/<target>.log and is printed only if
# it fails. Exits non-zero if any target failed.
#
# Display: none of its own. Run under `sigc progress` (make ci / make test),
# it sends events to sigc's renderer (SIGMA_PROGRESS_FD; see
# sigma/compiler/driver/progress.sig), which draws the live footer:
#
#   ✓ bootstrap 0:32
#   ✓ sigil 1:27
#   ⠹ make ci · 6/15 suites · 1:48
#   [▰▰▰▰▰▰▰▱▱▱▱▱▱▱▱▱▱▱▱▱] 40% · running fe-core
#     └─ fe-core, project, fe-unit
#
# and at the end one receipt line. Without a renderer: one line per target.
set -u
# CI_NICE=1 runs below interactive work: SCHED_IDLE where chrt allows it
# (only runs on CPU time nothing else wants), else nice 19; idle I/O class
# either way. Off by default: on a host with steady background load
# SCHED_IDLE can starve the gates (126 s -> 211 s for make ci).
if [ "${CI_NICE:-0}" != 0 ] && [ -z "${GATES_NICED:-}" ]; then
    export GATES_NICED=1
    io=(); ionice -c3 true 2>/dev/null && io=(ionice -c3)
    chrt --idle 0 true 2>/dev/null && exec chrt --idle 0 "${io[@]}" "$BASH" "$0" "$@"
    exec nice -n 19 "${io[@]}" "$BASH" "$0" "$@"
fi
# Default: nice 10 and the idle I/O class, so the desktop stays responsive
# without SCHED_IDLE's starvation (CI_NICE=0 GATES_NICED=1 skips it).
if [ -z "${GATES_NICED:-}" ]; then
    export GATES_NICED=1
    io=(); ionice -c3 true 2>/dev/null && io=(ionice -c3)
    exec nice -n 10 "${io[@]}" "$BASH" "$0" "$@"
fi
sides=()
while [ "${1:-}" = --side ]; do sides+=("$2"); shift 2; done
label=$1; jobs=$2; shift 2
targets=("${sides[@]}" "$@"); n=${#targets[@]}
nside=${#sides[@]}
# One CPU budget for the whole run: each target's own -j gets a share of the
# cores instead of all of them (4 suites x nproc used to mean 32+ processes).
# A nested gates.sh (test-all inside ci) splits its parent's share, not nproc.
ncpu=$(nproc 2>/dev/null || echo 4)
budget=${GATES_TARGET_JOBS:-$((ncpu * 3 / 2))}
((jobs > budget)) && jobs=$budget; ((jobs < 1)) && jobs=1
# no more targets side by side than CPUs: on 2 CPUs / 1 GB, four suites
# evicted each other's page cache (cold make ci 911 -> 760 CPU-s at 2)
((jobs > ncpu)) && jobs=$ncpu
GATES_TARGET_JOBS=$(( (budget + jobs + nside - 1) / (jobs + nside) ))
((GATES_TARGET_JOBS < 1)) && GATES_TARGET_JOBS=1
export GATES_TARGET_JOBS

# Shared job pool (CI_POOL=0 opts out): a FIFO with one byte per CPU but
# CI_HEADROOM (each running target also has its first job without one). sigc test takes a byte before each extra case; a nested
# gates.sh takes one before each extra target. Idle CPUs flow to whichever
# suite has work, and the total stays near nproc.
pool=0 jsfd= pool_n=0
if [ -n "${SIGMA_JOBSERVER:-}" ] && [ -p "$SIGMA_JOBSERVER" ]; then
    exec {jsfd}<>"$SIGMA_JOBSERVER"; pool=1
elif [ "${CI_POOL:-1}" != 0 ] && command -v mkfifo >/dev/null; then
    export SIGMA_JOBSERVER=$PWD/build/gates/jobserver.$$; mkdir -p build/gates
    rm -f "$SIGMA_JOBSERVER"
    if mkfifo "$SIGMA_JOBSERVER" 2>/dev/null; then
        exec {jsfd}<>"$SIGMA_JOBSERVER"; pool=2
        # CI_HEADROOM CPUs stay free for the host and the desktop (default 2).
        # The running targets' free first jobs are not taken off the pool:
        # most targets spend much of their time in serial steps or waiting
        # on qemu, and reserving a CPU for each starved the sigc test suites
        # (4 targets + 1 side on 8 CPUs left 2 bytes; fe-core ran 27 s alone,
        # 4 min in ci). Concurrency stays within ncpu + the running targets.
        pool_n=$((ncpu - ${CI_HEADROOM:-2})); ((pool_n < 0)) && pool_n=0
        ((pool_n)) && printf "%${pool_n}s" '' >&$jsfd
    else
        unset SIGMA_JOBSERVER
    fi
fi
# with a pool, -j is only a cap; the pool decides
((pool)) && GATES_TARGET_JOBS=$ncpu
held=0
# read -t would drop a byte that lands as the timeout fires (bash 5.2), and a
# blocking read stalls this loop when another client wins the byte. So poll
# with -t 0 (consumes nothing), then take it with one non-blocking read(2) on
# a separate open of the FIFO: it gets the byte or EAGAIN, never loses one.
pool_take() {
    ((pool)) || return 0
    read -t 0 -u "$jsfd" 2>/dev/null || return 1
    [ -n "$(dd if="$SIGMA_JOBSERVER" bs=1 count=1 iflag=nonblock 2>/dev/null)" ] || return 1
    held=$((held + 1))
}
pool_give() { ((pool && held > 0)) || return 0; printf + >&$jsfd; held=$((held - 1)); }
# Memory admission: don't start a target while the memory left is below this
# (MB). Inside a memory cgroup with a limit (a container of 64 MB) the room
# is that limit less what its processes hold (rss + swap; page cache is given
# back), as sigc's own schedulers count it (driver drv_mem_room_mb); the
# reserve is then one small job, and the governor below runs without
# CI_SWAP_LIMIT, pulling pool tokens while the room is short.
mem_cg=
if read -r l < <(grep -E '^[0-9]+:([^:]*,)?memory(,[^:]*)?:' /proc/self/cgroup 2>/dev/null); then
    rel=${l##*:}; mnt=$(awk '$3 == "cgroup" && $4 ~ /(^|,)memory(,|$)/ {print $2; exit}' /proc/mounts)
    [ -n "$mnt" ] && [ -r "$mnt$rel/memory.limit_in_bytes" ] && mem_cg="v1:$mnt$rel"
elif read -r l < <(grep -E '^0::' /proc/self/cgroup 2>/dev/null); then
    [ -r "/sys/fs/cgroup${l#0::}/memory.max" ] && mem_cg="v2:/sys/fs/cgroup${l#0::}"
fi
mem_cg_room() {  # MB, or nothing when there is no limit
    local d=${mem_cg#*:} lim used
    case $mem_cg in
    v1:*) lim=$(cat "$d/memory.limit_in_bytes")
          used=$(awk '$1 == "total_rss" || $1 == "total_swap" {s += $2} END {print s + 0}' "$d/memory.stat") ;;
    v2:*) lim=$(cat "$d/memory.max"); [ "$lim" = max ] && return
          used=$(( $(awk '$1 == "anon" {print $2}' "$d/memory.stat") + $(cat "$d/memory.swap.current" 2>/dev/null || echo 0) )) ;;
    *) return ;;
    esac
    ((lim > 0 && lim < 1099511627776)) && echo $(( (lim - used) / 1048576 ))
}
mem_limited=0
[ -n "$(mem_cg_room)" ] && mem_limited=1
# the children (sigc's schedulers, std::test) read the same group's room
((mem_limited)) && export SIGMA_MEMCG=$mem_cg
if ((mem_limited)); then
    mem_reserve=${SIGMA_MEM_RESERVE:-${SIGMA_JOB_MB:-28}}
    # one target at a time (GATES_MEM_TARGETS): each holds a runner, its job
    # processes and their compiles, so two side by side leave no room for
    # either's own -j; the target's jobs take every core instead
    jobs=${GATES_MEM_TARGETS:-1}
    GATES_TARGET_JOBS=$budget
else
    # a quarter of RAM, at most 1.5 GB (an 8 GB desktop: 1.5 GB; a 1 GB box: 256 MB)
    q=$(awk '/^MemTotal:/ {print int($2 / 4096)}' /proc/meminfo 2>/dev/null); q=${q:-1536}; ((q > 1536)) && q=1536
    mem_reserve=${SIGMA_MEM_RESERVE:-$q}
fi
mem_avail() {
    local r; r=$(mem_cg_room)
    if [ -n "$r" ]; then echo "$r"; return; fi
    awk '/^MemAvailable:/ {print int($2 / 1024)}' /proc/meminfo 2>/dev/null || echo 999999
}
# Pressure governor (outermost run only, opt-in: CI_SWAP_LIMIT=N turns it on;
# measured 2026-11-21 it cost ~25% wall time for no clear swap or latency gain
# when measured): while the kernel swaps out more than
# CI_SWAP_LIMIT pages/s, or MemAvailable is under the reserve, pull pool tokens
# out of circulation (every sigc test client slows down too) and start no new
# target; give them back one per second once it has been calm for 3 s. Swap
# here is usually zram: swapping out evicts the desktop, swapping it back in
# is the lag.
swap_limit=${CI_SWAP_LIMIT:-0}
withheld=0 pressured=0 calm=0 last_pswpout=
pswpout() { awk '$1 == "pswpout" {print $2}' /proc/vmstat 2>/dev/null || echo 0; }
govern() {
    ((pool == 2 && (swap_limit > 0 || mem_limited))) || return 0
    local now rate; now=$(pswpout)
    [ -n "$last_pswpout" ] || last_pswpout=$now
    rate=$((now - last_pswpout)); last_pswpout=$now
    if ((swap_limit > 0 && rate > swap_limit)) || (($(mem_avail) < mem_reserve)); then
        pressured=1 calm=0
        # take up to half the free tokens per second, at most all of them
        local k=$(( (pool_n - withheld + 1) / 2 ))
        while ((k-- > 0 && withheld < pool_n)) && read -t 0 -u "$jsfd" 2>/dev/null \
              && [ -n "$(dd if="$SIGMA_JOBSERVER" bs=1 count=1 iflag=nonblock 2>/dev/null)" ]; do
            withheld=$((withheld + 1))
        done
    else
        calm=$((calm + 1))
        if ((calm >= 3)); then
            pressured=0
            ((withheld > 0)) && { printf + >&$jsfd; withheld=$((withheld - 1)); }
        fi
    fi
}
release_withheld() { while ((withheld > 0)); do printf + >&$jsfd; withheld=$((withheld - 1)); done; }
logdir=build/gates; mkdir -p "$logdir"

# Gate cache (CI_CACHE=0 or SIGMA_TEST_NOCACHE=1 opt out): a target that
# passed is not run again while the whole tree is as it was then. The key
# (GATES_WORLD, computed once and handed to nested runs) hashes the tree as
# git sees it (HEAD's tree, then every changed, added, deleted or untracked
# path and the contents of those still there), the toolchain in build/, the
# external tools the gates call (resolved path, size, mtime) and the SIGMA_,
# SIGIL, SIGLD, QEMU_ and ARM32_CC settings. Any edit anywhere misses every
# stamp; the suites' own finer caches (sigc test, sigil_suite, bootstrap) then
# decide what really runs again.
gcache=
if [ "${CI_CACHE:-1}" != 0 ] && [ "${SIGMA_TEST_NOCACHE:-0}" = 0 ] && command -v git >/dev/null; then
    if [ -z "${GATES_WORLD:-}" ]; then
        GATES_WORLD=$( {
            git rev-parse HEAD^{tree} || echo no-head
            git status --porcelain=v1 -z --untracked-files=all | tr '\0' '\n'
            git status --porcelain=v1 -z --untracked-files=all | tr '\0' '\n' | cut -c4- |
                while IFS= read -r f; do [ -f "$f" ] && sha256sum -- "$f"; done
            for f in build/sigc build/sigil build/sigld build/sigcc; do [ -f "$f" ] && sha256sum "$f"; done
            for t in python3 nasm gdb-multiarch qemu-x86_64 qemu-aarch64 qemu-riscv64 qemu-arm \
                     x86_64-linux-gnu-gcc aarch64-linux-gnu-gcc riscv64-linux-gnu-gcc \
                     x86_64-linux-gnu-as aarch64-linux-gnu-as riscv64-linux-gnu-as \
                     x86_64-linux-gnu-ld aarch64-linux-gnu-ld arm-none-eabi-as arm-none-eabi-gcc \
                     x86_64-linux-musl-gcc aarch64-linux-musl-gcc riscv64-linux-musl-gcc \
                     llvm-objcopy cc clang ld.lld \
                     arm-none-eabi-ld clang-19 ld.lld-19; do
                p=$(command -v "$t") && ls -lLn --time-style=+%s "$p"
            done
            env | grep -E '^(SIGMA_|SIGIL|SIGLD|QEMU_|ARM32_CC)' |
                grep -vE '^SIGMA_(PROGRESS_FILE|JOBSERVER|TEST_JOBS|JOBS)=' | LC_ALL=C sort
        } 2>/dev/null | sha256sum | cut -c1-64 )
        export GATES_WORLD
    fi
    gcache=.sigma-cache/test-results/gates
    mkdir -p "$gcache" 2>/dev/null || gcache=
fi
stamp_of() { printf '%s/%s-%s-%s' "$gcache" "$label" "$1" "$GATES_WORLD"; }
# per-target wall times of this run, "name m:ss rc" (build/gates/LABEL.times)
: >"$logdir/$label.times"
# a marker for the temp-file audit at the end (outermost run only)
[ -z "${SIGMA_JOBSERVER:-}" ] || ((pool != 2)) || touch "$logdir/.start.$$"
sigc=${SIGC:-build/sigc}
# the script a task name stands for
task_file() {
    case $1 in
    sigil-*) printf 'tools/tasks/sigil/%s.sigs' "${1#sigil-}";;
    *) printf 'tools/tasks/%s.sigs' "$1";;
    esac
}
# the renderer's event pipe (a number), claimed so the targets stay quiet
pfd=
case ${SIGMA_PROGRESS_FD:-} in ''|*[!0-9]*) ;; *) pfd=$SIGMA_PROGRESS_FD;; esac
export SIGMA_PROGRESS_FD=-
ev() { [ -n "$pfd" ] || return 0; local IFS=$'\t'; printf '%s\n' "$*" >&"$pfd" 2>/dev/null || pfd=; }

ok=+ bad=x
case "${LC_ALL:-${LC_CTYPE:-${LANG:-}}}" in *[Uu][Tt][Ff]-8*|*[Uu][Tt][Ff]8*) ok=✓ bad=✗;; esac
[ -n "${SIGMA_ASCII:-}" ] && ok=+ bad=x

declare -A pid_of=() start_of=()
active=0 tick=0 next=0 done_n=0 fail=() leaked=() t0=$SECONDS

clock() { local s=$1; printf '%d:%02d' $((s / 60)) $((s % 60)); }
elapsed() { clock $((SECONDS - t0)); }
# a line kept in the scrollback: through the renderer, else printed
say() {  # say ok|fail|note TEXT
    if [ -n "$pfd" ]; then ev "$1" "$2"; return; fi
    case $1 in ok) printf '  %s %s\n' "$ok" "$2";; fail) printf '  %s %s\n' "$bad" "$2";; *) printf '%s\n' "$2";; esac
}
# Case counts: each target's test programs keep "DONE TOTAL" files in
# $logdir/<t>.cases.d (SIGMA_PROGRESS_DIR, std::process::progress); the total
# is what each suite ran last time ($logdir/cases.last), known once every
# suite has run once
declare -A last_cases=() cur_cases=()
cases_file=$logdir/cases.last
[ -f "$cases_file" ] && while read -r k v; do last_cases[$k]=$v; done < "$cases_file"
cases_sent=
cases_of() { cat "$logdir/$1.cases.d/"* 2>/dev/null | awk '{s += $1} END {print s + 0}'; }
tally() {  # send the case count when it changed
    [ -n "$pfd" ] || return 0
    local i t d=0 tot=0 known=1 c
    for ((i = 0; i < n; i++)); do
        t=${targets[i]}
        if [ -n "${pid_of[$i]:-}" ]; then c=$(cases_of "$t"); else c=${cur_cases[$t]:-0}; fi
        d=$((d + c))
        if [ -n "${last_cases[$t]:-}" ]; then
            tot=$((tot + (c > last_cases[$t] ? c : last_cases[$t])))
        else known=0; fi
    done
    ((known)) || tot=0
    [ "$d $tot" = "$cases_sent" ] && return 0
    cases_sent="$d $tot"; ev cases "$d" "$tot"
}
running() { local i out=''; for i in "${!pid_of[@]}"; do out+="${targets[i]}, "; done; printf '%s' "${out%, }"; }

finish() {  # $1 = index, $2 = exit status
    local i=$1 rc=$2 t=${targets[$1]} d
    d=$(clock $((SECONDS - start_of[$1])))
    done_n=$((done_n + 1))
    printf '%s %s %d\n' "$t" "$d" "$rc" >>"$logdir/$label.times"
    cur_cases[$t]=$(cases_of "$t")
    [ "$rc" -eq 0 ] && [ -n "$gcache" ] && : >"$(stamp_of "$t")"
    ev stop "$t"
    if [ "$rc" -eq 0 ]; then
        say ok "$t $d"
    else
        fail+=("$t")
        say fail "$t $d (log: $logdir/$t.log)"
        while IFS= read -r l; do say note "        | $l"; done < <(tail -n 40 "$logdir/$t.log")
    fi
    ev count "$done_n" "$n"
}

launch() {
    local i=$next t=${targets[$next]}
    if [ -n "$gcache" ] && [ -f "$(stamp_of "$t")" ]; then
        # passed with this very tree: report it, start nothing (and give
        # back the pool byte the loop took to start it)
        ((i >= nside && pool == 1 && active > 0)) && pool_give
        next=$((next + 1)); done_n=$((done_n + 1))
        printf '%s cached 0\n' "$t" >>"$logdir/$label.times"
        cur_cases[$t]=${last_cases[$t]:-0}
        say ok "$t cached"
        ev count "$done_n" "$n"
        return
    fi
    # setsid: own process group, so a kill reaches grandchildren (qemu, test bins) too
    # GATES_TIME=1: each target's wall, user and system seconds in $label.cpu
    local timer=()
    [ -n "${GATES_TIME:-}" ] && timer=(/usr/bin/time -a -o "$logdir/$label.cpu" -f "$t %e %U %S")
    rm -rf "$logdir/$t.cases.d"; mkdir -p "$logdir/$t.cases.d"
    SIGMA_PROGRESS_DIR=$PWD/$logdir/$t.cases.d SIGMA_GATE=$t \
    SIGMA_JOBS=${SIGMA_JOBS:-1} SIGMA_TEST_JOBS=$GATES_TARGET_JOBS \
        setsid "${timer[@]}" "$sigc" run "$(task_file "$t")" >"$logdir/$t.log" 2>&1 &
    pid_of[$i]=$!; start_of[$i]=$SECONDS
    ev start "$t"; ev phase "running $t"
    ((i < nside && !mem_limited)) || active=$((active + 1))
    next=$((next + 1))
}

killall_groups() { local p; for p in "${pid_of[@]}"; do kill -TERM -- "-$p" 2>/dev/null; done; }
trap '((${#pid_of[@]})) && killall_groups; exit 130' INT TERM
ev begin "make $label" suites "$n"

next_at=0
declare -A requeued=()
while ((done_n < n)); do
    # under a memory limit the side targets wait their turn like the others
    while ((next < nside && !mem_limited)); do launch; done
    ((tick % 8 == 0)) && govern
    # under a memory limit at most one start a second: what a target holds
    # shows in the room only once it runs
    if ((mem_limited)); then
        if ((next < n && tick >= next_at)) && { ((active == 0)) || { ((active < jobs)) && ((!pressured)) && (($(mem_avail) >= mem_reserve)); }; } \
              && { ((pool != 1 || active == 0)) || pool_take; }; then
            launch; next_at=$((tick + 8))
        fi
    else
        while ((next < n && active < jobs)) && { ((active == 0)) || { ((!pressured)) && (($(mem_avail) >= mem_reserve)); }; } \
              && { ((pool != 1 || active == 0)) || pool_take; }; do launch; done
    fi
    sleep 0.12
    ((tick % 4 == 0)) && tally
    tick=$((tick + 1))
    ((${#pid_of[@]})) || continue
    for i in "${!pid_of[@]}"; do
        p=${pid_of[$i]}
        if ! kill -0 "$p" 2>/dev/null; then
            wait "$p"; rc=$?
            kill -0 -- "-$p" 2>/dev/null && leaked+=("${targets[$i]}") && kill -KILL -- "-$p" 2>/dev/null
            unset "pid_of[$i]"; ((i < nside && !mem_limited)) || { active=$((active - 1)); ((pool == 1)) && pool_give; }
            t=${targets[$i]}
            if ((rc == 137 && mem_limited && ${requeued[$t]:-0} < 3)); then
                # the OOM killer took it (a memory limit shared with the other
                # targets): it runs again once the others give memory back
                requeued[$t]=$(( ${requeued[$t]:-0} + 1 ))
                targets+=("$t"); n=$((n + 1))
                ev stop "$t"; ev count "$done_n" "$n"
                continue
            fi
            finish "$i" "$rc"
        fi
    done
done

tally
# the case counts for the next run's total
if ((${#cur_cases[@]})); then
    for k in "${!last_cases[@]}"; do [ -n "${cur_cases[$k]:-}" ] || cur_cases[$k]=${last_cases[$k]}; done
    for k in "${!cur_cases[@]}"; do printf '%s %s\n' "$k" "${cur_cases[$k]}"; done > "$cases_file.tmp" && mv -f "$cases_file.tmp" "$cases_file"
fi
ev phase "checking for leaks"
# Leak audit: processes a target left running (killed above), and pool bytes
# never given back (a runner died holding them).
if ((${#leaked[@]})); then
    say fail "leaked processes (killed): ${leaked[*]}"
    fail+=("${leaked[@]/%/:leak}")
fi
if ((pool == 2)); then
    release_withheld
    got=0
    while read -t 0 -u "$jsfd" && read -r -N1 -u "$jsfd" _; do got=$((got + 1)); done
    if ((got < pool_n)); then
        say fail "job pool: $((pool_n - got)) of $pool_n tokens never returned"
        fail+=(pool:leak)
    fi
    exec {jsfd}>&-; rm -f "$SIGMA_JOBSERVER"
    # temp files a crashed linker or cache writer left behind during this run
    tmps=$(find build .sigma-cache -newer "$logdir/.start.$$" \( -name '.sigld-tmp.*' -o -name '*.tmp.[0-9]*' \) 2>/dev/null | head -5)
    rm -f "$logdir/.start.$$"
    if [ -n "$tmps" ]; then
        say fail "temp files left behind:"
        while IFS= read -r l; do say note "      $l"; done <<<"$tmps"
        fail+=(tmp:leak)
    fi
fi
if ((${#fail[@]})); then
    if [ -n "$pfd" ]; then
        ev end fail "$label {bar} $((n - ${#fail[@]}))/$n suites passed · failed: ${fail[*]} ($(elapsed))"
    else
        printf '  %s %s  %d/%d passed, failed: %s  (%s)\n' "$bad" "$label" $((n - ${#fail[@]})) "$n" "${fail[*]}" "$(elapsed)"
    fi
    exit 1
fi
if [ -n "$pfd" ]; then
    cd_=${cases_sent%% *}
    ev end ok "$label {bar} $n/$n suites · ${cd_:-0} cases passed ($(elapsed))"
else
    printf '  %s %s  %d/%d passed  (%s)\n' "$ok" "$label" "$n" "$n" "$(elapsed)"
fi
