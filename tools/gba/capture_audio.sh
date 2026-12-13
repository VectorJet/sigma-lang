#!/bin/sh
# Record what mGBA actually plays: the ROM runs under Xvfb with its audio sent to a PulseAudio null
# sink, and the sink's monitor is recorded.
#   tools/gba/capture_audio.sh rom.gba out.raw [seconds]
# out.raw is 48000 Hz, 2 channels, signed 16-bit little endian (see pack/audiocheck.py). Exits 77 when
# the tooling (mgba-qt, xvfb-run, a PulseAudio server with pactl/parec) is missing.
rom=$1; out=$2; secs=${3:-8}
for t in mgba-qt xvfb-run pactl parec; do
	command -v $t >/dev/null 2>&1 || { echo "SKIP: $t not installed"; exit 77; }
done
pactl info >/dev/null 2>&1 || { echo "SKIP: no PulseAudio server"; exit 77; }
pactl list short sinks | grep -q gbatest || pactl load-module module-null-sink sink_name=gbatest >/dev/null 2>&1 \
	|| { echo "SKIP: cannot create a null sink"; exit 77; }
pkill -x mgba-qt 2>/dev/null; sleep 1
rm -f "$out"
# the recorder starts first, so the first sound the emulator makes is inside the recording
timeout "$secs" parec -d gbatest.monitor --format=s16le --rate=48000 --channels=2 > "$out" 2>/dev/null &
rec=$!
sleep 0.5
( PULSE_SINK=gbatest xvfb-run -a timeout $((secs + 6)) mgba-qt -3 "$rom" >/dev/null 2>&1 & )
wait $rec 2>/dev/null
pkill -x mgba-qt 2>/dev/null; pkill -x Xvfb 2>/dev/null
[ -s "$out" ] || { echo "FAIL: nothing recorded"; exit 1; }
exit 0
