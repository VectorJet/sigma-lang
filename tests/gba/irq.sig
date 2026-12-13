// interrupts: timer 1 overflows ~1024 times a second and is counted by the
// handler; wait[] sleeps until one; the keypad interrupt fires for a
// condition that is true right away (all of an empty button set pressed).
use[gba];
use[gba::irq];
use[gba::timer];

func main[] {
    timer::start_irq[1, 49152, 0];            // 16384 cycles per overflow
    irq::wait[16];                            // sleep until timer 1 (source 4) overflows
    gba::wait_vblank[];
    gba::wait_vblank[];
    gba::wait_vblank[];
    expr c = irq::count[4];
    expr v = irq::count[0];
    irq::keypad[0, true];
    gba::wait_vblank[];
    // 1 when it worked: the timer overflowed repeatedly, vblanks were counted,
    // the keypad interrupt fired (and the counters only ever count up)
    gba::write32[gba::EWRAM, (c > 10) as u32];
    gba::write32[gba::EWRAM + 4, (v > 0) as u32];
    gba::write32[gba::EWRAM + 8, (irq::count[12] > 0) as u32];
    gba::write32[gba::EWRAM + 12, (irq::count[4] >= c) as u32];
}
