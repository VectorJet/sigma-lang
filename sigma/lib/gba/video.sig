/*
 * gba/video — display setup and drawing, plus vertical-blank sync.
 *
 * Mode 3: 240x160, one 15-bit BGR colour per pixel straight in VRAM.
 * Mode 4: 240x160, one palette index (a byte) per pixel, two pages. Drawing
 *         goes to the page that is NOT on screen; flip[] shows it. VRAM only
 *         takes 16-bit writes, so a single mode-4 pixel is a read-modify-write.
 *
 * The drawing calls (pixel, clear, fill_rect) work in both modes; `c` is a
 * colour in mode 3 and a palette index in mode 4 (see set_color).
 */

use[gba::regs];
use[gba::dma];

const WIDTH: u32  = 240;
const HEIGHT: u32 = 160;

mut depth: u32  = 3; // 3 or 4: the current video mode
mut shown: u32  = 0; // mode 4: the page on screen (0 or 1)
mut extra: u16  = 0; // DISPCNT bits kept across mode changes and flips (sprites)
mut target: u32 = 0; // mode 4: draw here instead of the hidden page (0 = no)

// BIOS VBlankIntrWait, in runtime/gba/crt0.s: the CPU sleeps until the next
// vertical-blank interrupt
foreign "C" {
    func __gba_vblank_wait[];
}

// wait for the next vertical blank (scanline 160); the picture is not being
// drawn then, so VRAM can change without tearing
#[unsafe_ffi]
func wait_vblank[] {
    __gba_vblank_wait[];
}

// vertical blanks since power-on (counted by the interrupt handler)
func frames[] return[u32] {
    return regs::read32[regs::FRAME_COUNT];
}

// DISPCNT: video mode 1 (BG0 and BG1 tiled, BG2 affine: rotation and scaling, see
// gba/affine_bg); bit n of `layers` enables layer n
func mode1[layers: u16] {
    set depth = 1;
    regs::write16[regs::REG_DISPCNT, 1 | (layers << 8) | extra];
}

// DISPCNT: video mode 2 (BG2 and BG3 both affine)
func mode2[layers: u16] {
    set depth = 2;
    regs::write16[regs::REG_DISPCNT, 2 | (layers << 8) | extra];
}

// DISPCNT: video mode 3 with background 2 enabled
func mode3[] {
    set depth = 3;
    regs::write16[regs::REG_DISPCNT, 1027 | extra];
}

// DISPCNT: video mode 0 (tiled backgrounds, see gba/tile) with the given
// layers on: bit n of `layers` enables layer n
func mode0[layers: u16] {
    set depth = 0;
    regs::write16[regs::REG_DISPCNT, (layers << 8) | extra];
}

// DISPCNT: video mode 4, page 0 on screen, drawing into page 1
func mode4[] {
    set depth = 4;
    set shown = 0;
    regs::write16[regs::REG_DISPCNT, 1028 | extra];
}

// sprites on (or off) with one-dimensional tile mapping; call after mode3/mode4
func objects[on: bool] {
    if[on] {
        set extra = 4160; // OBJ enable 0x1000 | 1D mapping 0x40
    } else {
        set extra = 0;
    };
    regs::write16[regs::REG_DISPCNT, (regs::read16[regs::REG_DISPCNT] & 61375) | extra];
}

// a colour from 5-bit channels (0..31)
func rgb[r: u16, g: u16, b: u16] return[u16] {
    return (r & 31) | ((g & 31) << 5) | ((b & 31) << 10);
}

// mode 4: palette entry i (0..255) becomes colour c; entry 0 is the backdrop
func set_color[i: u32, c: u16] {
    regs::write16[regs::PALRAM + i * 2, c];
}

func is_mode4[] return[bool] {
    return depth == 4;
}

// mode 4: draw into a 38400-byte buffer at `buf` (an off-screen layer, e.g.
// in EWRAM) instead of the hidden page; set_target[0] goes back to the page
func set_target[buf: u32] {
    set target = buf;
}

// mode 4: where drawing goes: the target buffer, else the hidden page
func back_page[] return[u32] {
    if[target != 0] {
        return target;
    };
    if[shown == 0] {
        return regs::VRAM + 40960;
    };
    return regs::VRAM;
}

// mode 4: show the page just drawn (in the next vertical blank) and start
// drawing into the other one, whose contents are the frame before last
func flip[] {
    wait_vblank[];
    set shown = 1 - shown;
    regs::write16[regs::REG_DISPCNT, 1028 | extra | ((shown as u16) << 4)];
}

func pixel[x: u32, y: u32, c: u16] {
    if[depth == 3] {
        regs::write16[regs::VRAM + (y * 240 + x) * 2, c];
        return;
    };
    expr off = y * 240 + x;
    expr a   = back_page[] + (off & 4294967294);
    expr cur = regs::read16[a];
    if[(off & 1) == 0] {
        regs::write16[a, (cur & 65280) | (c & 255)];
    } else {
        regs::write16[a, (cur & 255) | ((c & 255) << 8)];
    };
}

// mode 3 only
func get_pixel[x: u32, y: u32] return[u16] {
    return regs::read16[regs::VRAM + (y * 240 + x) * 2];
}

func clear[c: u16] {
    if[depth == 3] {
        expr w: u32 = (c as u32) | ((c as u32) << 16);
        dma::fill32[regs::VRAM, w, 9600 * 2];
        return;
    };
    expr b: u32 = (c & 255) as u32;
    expr w: u32 = b | (b << 8) | (b << 16) | (b << 24);
    dma::fill32[back_page[], w, 9600];
}

// a w x h rectangle with its top-left corner at (x, y), clipped to the screen
func fill_rect[x: u32, y: u32, w: u32, h: u32, c: u16] {
    mut xe: u32 = x + w;
    mut ye: u32 = y + h;
    if[xe > 240] {
        set xe = 240;
    };
    if[ye > 160] {
        set ye = 160;
    };
    limit[j = y as i64][j < ye as i64][j += 1] {
        mut i: u32 = x;
        if[depth == 4 && (i & 1) == 1 && i < xe] {
            pixel[i, j as u32, c];
            set i = i + 1;
        };
        // mode 4: whole 16-bit words (two pixels) in the middle of the span
        if[depth == 4] {
            expr pair: u16 = ((c & 255) << 8) | (c & 255);
            expr row: u32  = back_page[] + (j as u32) * 240;
            limit[i + 1 < xe] {
                regs::write16[row + i, pair];
                set i = i + 2;
            };
        };
        limit[i < xe] {
            pixel[i, j as u32, c];
            set i = i + 1;
        };
    };
}
