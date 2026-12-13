/*
 * gba/timer — the four 16-bit timers. Timer 3 is the free-running clock
 * (start / ticks: 16.78 MHz / 1024, about 16384 ticks per second, wrapping
 * every 4 s; a source of entropy). Timers 0..2 are for interrupts
 * (start_irq) and timer 0 also paces PCM sound (gba/sound).
 */

use[gba::regs];
use[gba::irq];

const TIMERS: u32 = 67109120; // 0x04000100: timer n counter/reload at +4n, control at +4n+2

// prescaler selects: 0 = every cycle, 1 = /64, 2 = /256, 3 = /1024
func start[] {
    regs::write16[TIMERS + 12, 0];
    regs::write16[TIMERS + 14, 131]; // enable | /1024
}

func ticks[] return[u16] {
    return regs::read16[TIMERS + 12];
}

// timer n counts up from `reload` and interrupts (source irq::TIMER0 + n)
// each time it overflows 65536; period = (65536 - reload) * prescaler cycles
func start_irq[n: u32, reload: u16, prescale: u16] {
    regs::write16[TIMERS + n * 4, reload];
    regs::write16[TIMERS + n * 4 + 2, 192 | prescale]; // enable | irq | prescaler
    irq::enable[irq::TIMER0 + n];
}

func stop[n: u32] {
    regs::write16[TIMERS + n * 4 + 2, 0];
}

// the counter of timer n right now
func read[n: u32] return[u16] {
    return regs::read16[TIMERS + n * 4];
}
