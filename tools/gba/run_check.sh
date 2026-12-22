#!/bin/sh
# Run a ROM in mGBA (headless via Xvfb) until main returns, then check memory.
#   tools/gba/run_check.sh rom.gba rom.elf  "ADDR=VAL[,VAL...]" ...
# Each check is a hex address and the halfwords expected there. Needs mgba-qt,
# xvfb-run and gdb-multiarch; exits 77 (skipped) when one is missing.
set -e
rom=$1; elf=$2; shift 2
. "$(dirname "$0")/wait_gdb.sh"
for t in mgba-qt xvfb-run gdb-multiarch; do
	command -v $t >/dev/null 2>&1 || { echo "SKIP: $t not installed"; exit 77; }
done
# an address is hex, or a symbol of the ELF (resolved with nm)
resolve() {
	case $1 in 0x*) echo "$1" ;; *) arm-none-eabi-nm "$elf" | awk -v s="$1" '$3==s{print "0x"$1}' ;; esac
}
sym=${HALT:-__main_returned}   # HALT=__gba_hang for programs that must panic; SKIP=n ignores the first n hits; THEN=symbol [THEN_SKIP=n] then runs on to a second stop
halt=$(arm-none-eabi-nm "$elf" | awk -v s="$sym" '$3==s{print "0x"$1}')
[ -n "$halt" ] || { echo "FAIL: $sym is not a symbol of $elf (inlined? see GBA_STOPS in build_rom.sh)"; exit 1; }
cmd=$(mktemp); log=$(mktemp)
{ echo "set pagination off"; echo "target remote :2345"; echo "break *$halt"; echo "ignore 1 ${SKIP:-0}"; echo "continue"
  # THEN=symbol: after that stop, run on to a second symbol (THEN_SKIP=n hits ignored); KEEP_SAV=1 keeps the .sav file between runs
  if [ -n "$THEN" ]; then
    then=$(resolve "$THEN")
    echo "delete 1"; echo "break *$then"; echo "ignore 2 ${THEN_SKIP:-0}"; echo "continue"
  fi
  i=0
  for c in "$@"; do i=$((i+1)); a=$(resolve "${c%%=*}"); n=$(echo "${c#*=}" | tr ',' '\n' | wc -l); printf "echo @@CHK%s\\\\n\\n" "$i"; echo "x/${n}hx $a"; done
  echo "kill"; } > "$cmd"
# a save file left by an earlier run would change the game (KEEP_SAV=1 keeps it)
[ -n "$KEEP_SAV" ] || rm -f "${rom%.gba}.sav"
pkill -x mgba-qt 2>/dev/null || true
sleep 0.2
xvfb-run -a timeout 60 mgba-qt -g "$rom" >/dev/null 2>&1 &
pid=$!
wait_gdb || { echo "FAIL: mGBA gdb stub did not start"; kill $pid 2>/dev/null || true; rm -f "$cmd" "$log"; exit 1; }
timeout 40 gdb-multiarch -q -batch -x "$cmd" > "$log" 2>&1 || true
kill $pid 2>/dev/null || true; pkill -x mgba-qt 2>/dev/null || true; pkill -x Xvfb 2>/dev/null || true; wait $pid 2>/dev/null || true
grep -q "Breakpoint [12], " "$log" || { echo "FAIL: never reached $sym"; cat "$log"; rm -f "$cmd" "$log"; exit 1; }
rc=0
i=0
for c in "$@"; do
	i=$((i+1)); a=$(resolve "${c%%=*}"); want=$(echo "${c#*=}" | tr ',' ' ')
	# gdb prints 8 halfwords per line: join every line of this check's dump
	got=$(awk -v m="@@CHK$i" '$0==m{on=1;next} /^@@CHK/{on=0} on && /^0x/' "$log" | sed 's/^[^\t]*\t//' | tr -s '\t ' ' ' | tr '\n' ' ' | sed 's/^ //;s/ $//')
	[ "$got" = "$want" ] || { echo "FAIL: $a: got '$got', want '$want'"; rc=1; }
done
rm -f "$cmd" "$log"
exit $rc
