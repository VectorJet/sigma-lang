#!/bin/sh
# Run a ROM in mGBA (headless via Xvfb) to a symbol and dump video memory to files.
#   tools/gba/dump_mem.sh rom.gba rom.elf outdir [symbol] [skip]
# Writes outdir/{vram,pal,oam,ewram,io}.bin (VRAM 96 KiB, palette 1 KiB, OAM 1 KiB,
# EWRAM (all 256 KiB), IO 1 KiB) when the program reaches `symbol` (default
# __main_returned) for the (skip+1)th time. Exits 77 when the tooling is missing.
set -e
rom=$1; elf=$2; out=$3; sym=${4:-__main_returned}; skip=${5:-0}
. "$(dirname "$0")/wait_gdb.sh"
for t in mgba-qt xvfb-run gdb-multiarch; do
	command -v $t >/dev/null 2>&1 || { echo "SKIP: $t not installed"; exit 77; }
done
halt=$(arm-none-eabi-nm "$elf" | awk -v s="$sym" '$3==s{print "0x"$1}')
[ -n "$halt" ] || { echo "no symbol $sym in $elf"; exit 1; }
mkdir -p "$out"
cmd=$(mktemp); log=$(mktemp)
{ echo "set pagination off"; echo "target remote :2345"; echo "break *$halt"; echo "ignore 1 $skip"; echo "continue"
  echo "dump binary memory $out/vram.bin 0x06000000 0x06018000"
  echo "dump binary memory $out/pal.bin 0x05000000 0x05000400"
  echo "dump binary memory $out/oam.bin 0x07000000 0x07000400"
  echo "dump binary memory $out/ewram.bin 0x02000000 0x02040000"
  echo "dump binary memory $out/io.bin 0x04000000 0x04000400"
  echo "kill"; } > "$cmd"
rm -f "${rom%.gba}.sav"
pkill -x mgba-qt 2>/dev/null || true
sleep 0.2
xvfb-run -a timeout 90 mgba-qt -g "$rom" >/dev/null 2>&1 &
pid=$!
wait_gdb || { echo "FAIL: mGBA gdb stub did not start"; kill $pid 2>/dev/null || true; rm -f "$cmd" "$log"; exit 1; }
timeout 60 gdb-multiarch -q -batch -x "$cmd" > "$log" 2>&1 || true
kill $pid 2>/dev/null || true; pkill -x mgba-qt 2>/dev/null || true; pkill -x Xvfb 2>/dev/null || true; wait $pid 2>/dev/null || true
grep -q "Breakpoint 1, " "$log" || { echo "FAIL: never reached $sym"; cat "$log"; rm -f "$cmd" "$log"; exit 1; }
rm -f "$cmd" "$log"
