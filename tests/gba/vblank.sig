// vblank interrupt: wait_vblank sleeps in the BIOS and the handler counts
// frames. Ten waits advance the counter by ten.
use[gba];

func main[] {
    gba::wait_vblank[];
    expr start = gba::frames[];
    limit[i = 0][i < 10][i += 1] {
        gba::wait_vblank[];
    };
    gba::write32[gba::EWRAM, gba::frames[] - start];
}
