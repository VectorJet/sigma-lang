// as from a type wider than 64 bits to a narrower one: what fits is kept, and
// a value with anything in the bits cut off traps (R013).
// expect-out: -5 -128 127 255
// expect-out: -9223372036854775808 9223372036854775807 18446744073709551615
// expect-out: 77 0
// expect-exit: 13
use[std::io];

func to_i8[x: i128] return[i8] { return x as i8; }
func to_i64[x: i128] return[i64] { return x as i64; }
func to_u8[x: u128] return[u8] { return x as u8; }
func to_u64[x: u128] return[u64] { return x as u64; }
func to_u100[x: u[200]] return[u[100]] { return x as u[100]; }
func low[x: u128] return[u8] { return x as[truncate, u8]; }

func main[] {
    expr one: i128 = 1;
    io::print[to_i8[-5], " ", to_i8[-128], " ", to_i8[127], " ", to_u8[255], "\n"];
    io::print[to_i64[0 - (one << 63)], " ", to_i64[(one << 63) - 1], " ", to_u64[18446744073709551615], "\n"];
    io::print[to_u100[77] as i64, " ", low[256], "\n"];
    io::out[to_u8[256]];
}
