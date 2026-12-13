#!/bin/sh
# Run a ROM in mGBA under a virtual display and save what the screen shows.
#   tools/gba/screenshot.sh rom.gba out.png [seconds]
# The picture is the emulator window's game area at 3x scale (720x480 pixels).
# Needs mgba-qt, xvfb-run and ImageMagick's `import`; exits 77 when missing.
rom=$1; out=$2; secs=${3:-5}
for t in mgba-qt xvfb-run import; do
	command -v $t >/dev/null 2>&1 || { echo "SKIP: $t not installed"; exit 77; }
done
pkill -x mgba-qt 2>/dev/null; sleep 0.2
xvfb-run -a -s "-screen 0 1920x2048x24" sh -c "mgba-qt -3 '$rom' >/dev/null 2>&1 & sleep $secs; import -window root '$out'.full.png; pkill -x mgba-qt"
# The window's place on the display is up to the X server (it has moved
# between versions), so find it: the window is the only non-black area; its
# menu bar is the light rows at its top, and the game area (720x480 at 3x)
# starts right below them.
python3 -I - "$out" <<'PY'
import sys
from PIL import Image
out = sys.argv[1]
im = Image.open(out + ".full.png").convert("RGB")
box = im.getbbox()
if box is None:
    sys.exit("screenshot: nothing on the display")
x0, y0 = box[0], box[1]
y = y0
while y < im.height and sum(im.getpixel((x0 + 2, y))) > 3 * 200:
    y += 1
im.crop((x0, y, x0 + 720, y + 480)).save(out)
PY
rm -f "$out.full.png"
