// as from an unsigned type to a narrower signed one: what fits is kept, and
// the first value that does not fit traps (R013).
// expect-out: 0 5 127
// expect-out: 0 5 32767
// expect-out: 0 5 2147483647
// expect-out: 127 32767 127
// expect-out: 5
// expect-exit: 13
use[std::io];

func to_i8[x: u64] return[i8] { return x as i8; }
func to_i16[x: u64] return[i16] { return x as i16; }
func to_i32[x: u64] return[i32] { return x as i32; }
func word_to_i8[x: u32] return[i8] { return x as i8; }
func word_to_i16[x: u32] return[i16] { return x as i16; }
func half_to_i8[x: u16] return[i8] { return x as i8; }
func generic[T: num][x: u64] return[T] { return x as T; }

func main[] {
    io::print[to_i8[0], " ", to_i8[5], " ", to_i8[127], "\n"];
    io::print[to_i16[0], " ", to_i16[5], " ", to_i16[32767], "\n"];
    io::print[to_i32[0], " ", to_i32[5], " ", to_i32[2147483647], "\n"];
    io::print[word_to_i8[127], " ", word_to_i16[32767], " ", half_to_i8[127], "\n"];
    io::print[generic[i32][5], "\n"];
    io::out[to_i32[2147483648]];
}
