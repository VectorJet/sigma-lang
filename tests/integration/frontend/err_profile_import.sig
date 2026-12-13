// The call rule holds across modules: the callee's .sigi carries its
// profile, and plain promises none (book 17.9.3): S119.
// expect-error: S119
use[tests::integration::frontend::mods::profmod];
use[isr from tests::integration::frontend::mods::profmod];
@profile[isr]
func f[a: u32] return[u32] {
    return profmod::plain[a];
}
func main[] {
}
