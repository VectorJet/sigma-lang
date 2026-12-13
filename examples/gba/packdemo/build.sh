#!/bin/sh
# Pack the demo's art, then build the ROM:  sh examples/gba/packdemo/build.sh [out.gba]
# The generated assets.{sig,s,bin,json} land in build/gba/packdemo/ next to a
# copy of main.sig (a program imports its generated module as a sibling).
set -e
root=$(cd "$(dirname "$0")/../../.." && pwd)
out=${1:-$root/build/gba/packdemo.gba}
gen=$root/build/gba/packdemo
mkdir -p "$gen"
"$root/tools/gba/gba-pack" "$root/examples/gba/packdemo/assets.toml" -o "$gen"
cp "$root/examples/gba/packdemo/main.sig" "$gen/main.sig"
GBA_ASSETS="$gen/assets.s" GBA_TITLE=PACKDEMO "$root/tools/gba/build_rom.sh" "$gen/main.sig" "$out"
