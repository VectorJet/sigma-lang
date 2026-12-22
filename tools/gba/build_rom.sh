#!/bin/sh
# Build a Game Boy Advance ROM from a Sigma program.
#   tools/gba/build_rom.sh prog.sig out.gba [-O0|-O1|-O2]
# Sigma -> sigIL (sigc -t arm32 -S) -> ARMv4T assembly (sigil) -> ELF (GNU as, sigld,
# runtime/gba/{crt0.s,gba.ld,ewram.sigil,rt_gba.sigil}, libgcc for division) -> raw binary
# (sigld --flat; GNU ld + objcopy when sigld is missing or SIGLD=none)
# -> header fixed with gbafix (logo + checksums).
#
# GBA_SAVE=sram|flash64|flash128|eeprom chooses the backup tag in the header
# (default sram), which is what emulators and flash carts use to present the
# matching save hardware. Keep it in step with the backend the program selects.
set -e
src=$1; out=$2; opt=${3:--O2}
[ -n "$src" ] && [ -n "$out" ] || { echo "usage: $0 prog.sig out.gba [-O0|-O1|-O2]" >&2; exit 2; }
save=${GBA_SAVE:-sram}
case $save in
	sram) save_as="" ;;
	flash64|flash512) save_as="--defsym GBA_SAVE_FLASH512=1" ;;
	flash128|flash1m) save_as="--defsym GBA_SAVE_FLASH1M=1" ;;
	eeprom) save_as="--defsym GBA_SAVE_EEPROM=1" ;;
	*) echo "GBA_SAVE must be sram, flash64, flash128 or eeprom" >&2; exit 2 ;;
esac
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=${GBA_TMP:-$root/build/gba}
mkdir -p "$tmp"
base=$(basename "$out" .gba)
GBAFIX=${GBAFIX:-$(command -v gbafix || echo /opt/devkitpro/tools/bin/gbafix)}

"$root/build/sigc" -t arm32 -S "$src" -o "$tmp/$base.sigil" >/dev/null
# GBA_STOPS: functions a debugger stops at, kept out of line so that they have
# an address (sigil would inline a small one away)
for f in ${GBA_STOPS:-}; do
	sed "s/^func \(.*@$f(\)/noinline func \1/" "$tmp/$base.sigil" > "$tmp/$base.stops" && mv "$tmp/$base.stops" "$tmp/$base.sigil"
done
cat "$root/runtime/gba/ewram.sigil" "$root/runtime/gba/rt_gba.sigil" "$tmp/$base.sigil" > "$tmp/$base.all.sigil"
"$root/build/sigil" -t arm32 -F "$opt" "$tmp/$base.all.sigil" > "$tmp/$base.s"
# raw @asm bodies travel as `# sigma-asm:` lines (as the sigc driver does)
sed -n 's/^# sigma-asm: //p' "$tmp/$base.sigil" >> "$tmp/$base.s"
arm-none-eabi-as -march=armv4t $save_as "$root/runtime/gba/crt0.s" -o "$tmp/crt0.o"
arm-none-eabi-as -march=armv4t "$root/runtime/gba/mixer.s" -o "$tmp/mixer.o"
arm-none-eabi-as -march=armv4t "$tmp/$base.s" -o "$tmp/$base.o"
assets_o=""
if [ -n "$GBA_ASSETS" ]; then
	arm-none-eabi-as -march=armv4t -I "$(dirname "$GBA_ASSETS")" "$GBA_ASSETS" -o "$tmp/$base.assets.o"
	assets_o="$tmp/$base.assets.o"
fi
libgcc=$(arm-none-eabi-gcc -mcpu=arm7tdmi -marm -mfloat-abi=soft -print-libgcc-file-name)
# sigld (Sigma's linker) links the ROM; GNU ld + objcopy when it is not
# built (with a note) or with SIGLD=none
sigld=${SIGLD:-$root/build/sigld}
if [ "$sigld" != none ] && [ ! -x "$sigld" ]; then
	echo "$0: note: sigld is not built (make build/sigld): linking with GNU ld" >&2
	sigld=none
fi
if [ "$sigld" != none ]; then
	"$sigld" -T "$root/runtime/gba/gba.ld" "$tmp/crt0.o" "$tmp/mixer.o" "$tmp/$base.o" $assets_o "$libgcc" \
		-o "$tmp/$base.elf" --flat "$out"
else
	arm-none-eabi-ld -z noexecstack -T "$root/runtime/gba/gba.ld" "$tmp/crt0.o" "$tmp/mixer.o" "$tmp/$base.o" $assets_o "$libgcc" \
		-o "$tmp/$base.elf"
	arm-none-eabi-objcopy -O binary "$tmp/$base.elf" "$out"
fi
"$GBAFIX" "$out" -t"${GBA_TITLE:-SIGMA}" -c"${GBA_CODE:-SGMA}" >/dev/null
echo "$out: $(wc -c < "$out") bytes"
