// x as T between signed and unsigned types of the same or a greater width: the
// value must fit (R013), and as[truncate, T] takes the bits as they are.
// expect-out: 9223372036854775807 0 2147483647 127
// expect-out: 18446744073709551615 -1 4294967295 -128
// expect-out: 1 63 8388607 5 3
// expect-exit: 13
use[std::io];

func to_u64[x: i64] return[u64] { return x as u64; }
func to_i64[x: u64] return[i64] { return x as i64; }
func to_i32[x: u32] return[i32] { return x as i32; }
func wider[x: i8] return[u64] { return x as u64; }

func main[] {
    io::print[to_i64[9223372036854775807], " ", to_u64[0], " ", to_i32[2147483647], " ", wider[127], "\n"];
    expr low: i64  = -1;
    expr top: u64  = 18446744073709551615;
    expr some: i32 = -1;
    expr byte_: u8 = 128;
    io::print[low as[truncate, u64], " ", top as[truncate, i64], " ", some as[truncate, u32], " ", byte_ as[truncate, i8], "\n"];
    // the expression alone shows that these fit
    io::print[(top >> 63) as i64, " ", (low & 63) as u64, " ", (top >> 41) as i64, " ", "hello".len as i64, " ", (top % 4) as i64, "\n"];
    expr none = wider[-1];
    io::print[none, "\n"];
}
