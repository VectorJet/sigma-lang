// Signed div/rem by powers of two, checked multiply via the signed high half, and
// fused add/sub overflow tests: results equal the unoptimised build's.
// expect-out: 0 0 0 0 0 0 true
// expect-out: 0 1 0 1 0 1 false
// expect-out: 0 -1 0 -1 0 -1 false
// expect-out: 3 1 0 7 0 7 false
// expect-out: -3 -1 0 -7 0 -7 false
// expect-out: 512 1 128 1 1 1 false
// expect-out: -512 -1 -128 -1 -1 -1 false
// expect-out: 4611686018427387903 1 1152921504606846975 7 9007199254740991 1023 false
// expect-out: -4611686018427387903 -1 -1152921504606846975 -7 -9007199254740991 -1023 false
// expect-out: -2 -1 2 1
// expect-out: 9223372036854775806 -9223372036854775806 9223372030926249001 -9223372030926249001 9223372036854775807 -9223372036854775808 18446744073709551615
use[std::io];
func d2[x: i64] return[i64] { return x / 2; }
func r2[x: i64] return[i64] { return x % 2; }
func d8[x: i64] return[i64] { return x / 8; }
func r8[x: i64] return[i64] { return x % 8; }
func d1k[x: i64] return[i64] { return x / 1024; }
func r1k[x: i64] return[i64] { return x % 1024; }
func w4[x: i32] return[i32] { return x / 4; }
func wr4[x: i32] return[i32] { return x % 4; }
func ev[x: i64] return[bool] { return x % 2 == 0; }
func m3[x: i64] return[i64] { return x * 3; }
func mm[x: i64, y: i64] return[i64] { return x * y; }
func a1[x: i64] return[i64] { return x + 1; }
func s1[x: i64] return[i64] { return x - 1; }
func au[x: u64, y: u64] return[u64] { return x + y; }
func main[] {
    mut xs: array[i64, 9];
    set xs[0] = 0; set xs[1] = 1; set xs[2] = 0 - 1; set xs[3] = 7; set xs[4] = 0 - 7;
    set xs[5] = 1025; set xs[6] = 0 - 1025; set xs[7] = 9223372036854775807; set xs[8] = 0 - 9223372036854775807;
    limit[i = 0][i < 9][i += 1] {
        expr x = xs[i];
        io::print[d2[x], " ", r2[x], " ", d8[x], " ", r8[x], " ", d1k[x], " ", r1k[x], " ", ev[x], "\n"];
    };
    io::print[
        w4[-9 as i32],
        " ",
        wr4[-9 as i32],
        " ",
        w4[9 as i32],
        " ",
        wr4[9 as i32],
        "\n",
        m3[3074457345618258602],
        " ",
        m3[0 - 3074457345618258602],
        " ",
        mm[3037000499, 3037000499],
        " ",
        mm[0 - 3037000499, 3037000499],
        " ",
        a1[9223372036854775806],
        " ",
        s1[0 - 9223372036854775807],
        " ",
        au[18446744073709551614, 1],
        "\n",
    ];
}
