// A raise in a comptime function reports where evaluation reached it: the
// first constant passes, the second is reported at its own call.
use[gfx];
const OK: i64 = gfx::check_sprite[32];
const BIG: i64 = gfx::check_sprite[80];
func main[] return[i64] { return OK; }
