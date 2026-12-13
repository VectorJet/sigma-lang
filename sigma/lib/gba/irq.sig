/*
 * gba/irq — interrupts. runtime/gba/crt0.s installs a handler that
 * acknowledges every interrupt and counts it per source; interrupts are always
 * on at the CPU (IME), a source only fires once its src is enabled in IE here
 * (and, for most sources, in its own register: timers in their control
 * register, the keypad in KEYCNT, vblank in DISPSTAT, which crt0 sets).
 *
 * Source numbers are the IE/IF src numbers.
 */

use[gba::regs];

const VBLANK: u32 = 0;
const HBLANK: u32 = 1;
const VCOUNT: u32 = 2;
const TIMER0: u32 = 3; // timers 0..3 are sources 3..6
const DMA0: u32   = 8; // DMA 0..3 are sources 8..11
const KEYPAD: u32 = 12;

const REG_KEYCNT: u32 = 67109170; // 0x04000132

foreign "C" {
    func __gba_irq_count[src: u32] return[u32];
    func __gba_intr_wait[mask: u32];
}

// how many times source `src` has fired since power-on
#[unsafe_ffi]
func count[src: u32] return[u32] {
    return __gba_irq_count[src];
}

// sleep (the CPU halts) until one of the sources in `mask` (src n = source n)
// fires; the interrupts must be enabled with enable[] first
#[unsafe_ffi]
func wait[mask: u32] {
    __gba_intr_wait[mask];
}

// let source `src` interrupt
func enable[src: u32] {
    regs::write16[regs::REG_IE, regs::read16[regs::REG_IE] | ((1 as u16) << (src as u16))];
}

func disable[src: u32] {
    regs::write16[regs::REG_IE, regs::read16[regs::REG_IE] & ((((1 as u16) << (src as u16)) ^^ 65535))];
}

// a keypad interrupt for the buttons in `keys` (gba KEY_* bits): with
// `all` false when any of them is pressed, with `all` true when all of them
// are pressed at once
func keypad[keys: u16, all: bool] {
    mut v: u16 = (keys & 1023) | 16384; // + keypad irq enable
    if[all] {
        set v = v | 32768;
    };
    regs::write16[REG_KEYCNT, v];
    enable[KEYPAD];
}
