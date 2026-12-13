// -O2 algebraic combine: overflow tests against a constant become range
// compares, constant multiplies/divides become shifts, and inverse pairs
// cancel.  Every value here sits exactly on the edge of what is allowed, so
// an off-by-one in a bound would trap or print something else.
// expect-out: 9223372036854775807;-9223372036854775808;-9223372036854775808;9223372036854775802;-9223372036854775807;9223372036854775807;
// expect-out: 2147483647;-2147483648;
// expect-out: 18446744073709551615;0;4294967295;
// expect-out: 9223372036854775806;-9223372036854775808;9223372036854775804;-9223372036854775808;9223372036854775806;-9223372036854775806;-9223372036854775806;9223372036854775806;-9223372036854775807;9223372036854775806;-9223372036854775806;
// expect-out: 2147483646;-2147483646;2147483646;-2147483646;18446744073709551612;4294967292;9223372036853727232;-9223372036854775808;
// expect-out: 9223372036854775802;-9223372036854775802;18446744073709551615;true;false;false;true;true;false;
// expect-out: 384;18446744073709551488;0;-1;0;
// expect-out: -1;-1;1;1;-268435456;0;1;0;0;5;
use[std::io];
func add5[x: i64] return[i64] { return x + 5; }
func sub5[x: i64] return[i64] { return x - 5; }
func addn5[x: i64] return[i64] { return x + (0 - 5); }
func a7[x: i32] return[i32] { return x + 7; }
func s7[x: i32] return[i32] { return x - 7; }
func ua6[x: u64] return[u64] { return x + 6; }
func ua6w[x: u32] return[u32] { return x + 6; }
func us6[x: u64] return[u64] { return x - 6; }
func neg[x: i64] return[i64] { return 0 - x; }
func m2[x: i64] return[i64] { return x * 2; }
func m4[x: i64] return[i64] { return x * 4; }
func m3[x: i64] return[i64] { return x * 3; }
func mn3[x: i64] return[i64] { return x * (0 - 3); }
func mm1[x: i64] return[i64] { return x * (0 - 1); }
func m6[x: i64] return[i64] { return x * 6; }
func w6[x: i32] return[i32] { return x * 6; }
func um6[x: u64] return[u64] { return x * 6; }
func uw6[x: u32] return[u32] { return x * 6; }
func m1m[x: i64] return[i64] { return x * 1048576; }
func w3m[x: i32] return[i32] { return x * 3; }
func canc[x: i64, y: i64] return[i64] { return (x + y) - y; }
func canc2[x: i64, y: i64] return[i64] { return (x - y) + y; }
func canc3[x: u64, y: u64] return[u64] { return (x ^^ y) ^^ y; }
func eqoff[x: i64] return[bool] { return x + 3 == 10; }
func neoff[x: i64] return[bool] { return x - 3 != 4; }
func eqsub[x: i64, y: i64] return[bool] { return x - y == 0; }
func sh[x: u64] return[u64] { return (x << 3) << 4; }
func shr2[x: u64] return[u64] { return (x >> 40) >> 30; }
func sar2[x: i64] return[i64] { return (x >> 40) >> 30; }
func dmin[x: i32] return[i32] { return x / 8; }
func rmin[x: i32] return[i32] { return x % 8; }
func dm[x: i32] return[i32] { return x / (0 - 2147483647 - 1); }
func rm[x: i32] return[i32] { return x % (0 - 2147483647 - 1); }
func p64[x: i64] { io::print[x, ";"]; }
func p32[x: i32] { io::print[x, ";"]; }
func pu[x: u64] { io::print[x, ";"]; }
func pw[x: u32] { io::print[x, ";"]; }
func pb[x: bool] { io::print[x, ";"]; }
func main[] {
    p64[add5[9223372036854775802]]; p64[sub5[0 - 9223372036854775803]];
    p64[addn5[0 - 9223372036854775803]]; p64[addn5[9223372036854775807]];
    p64[neg[9223372036854775807]]; p64[neg[0 - 9223372036854775807]]; io::print["\n"];
    p32[a7[2147483640]]; p32[s7[0 - 2147483641]]; io::print["\n"];
    pu[ua6[18446744073709551609]]; pu[us6[6]]; pw[ua6w[4294967289]]; io::print["\n"];
    p64[m2[4611686018427387903]]; p64[m2[0 - 4611686018427387904]];
    p64[m4[2305843009213693951]]; p64[m4[0 - 2305843009213693952]];
    p64[m3[3074457345618258602]]; p64[m3[0 - 3074457345618258602]];
    p64[mn3[3074457345618258602]]; p64[mn3[0 - 3074457345618258602]];
    p64[mm1[9223372036854775807]]; p64[m6[1537228672809129301]]; p64[m6[0 - 1537228672809129301]];
    io::print["\n"];
    p32[w6[357913941]]; p32[w6[0 - 357913941]]; p32[w3m[715827882]]; p32[w3m[0 - 715827882]];
    pu[um6[3074457345618258602]]; pw[uw6[715827882]];
    p64[m1m[8796093022207]]; p64[m1m[0 - 8796093022208]]; io::print["\n"];
    p64[canc[9223372036854775802, 5]]; p64[canc2[0 - 9223372036854775802, 5]];
    pu[canc3[18446744073709551615, 12345]];
    pb[eqoff[7]]; pb[eqoff[8]]; pb[neoff[7]]; pb[neoff[8]]; pb[eqsub[5, 5]]; pb[eqsub[5, 6]];
    io::print["\n"];
    pu[sh[3]]; pu[sh[18446744073709551615]]; pu[shr2[18446744073709551615]];
    p64[sar2[0 - 1]]; p64[sar2[9223372036854775807]]; io::print["\n"];
    p32[dmin[0 - 9 as i32]]; p32[rmin[0 - 9 as i32]]; p32[dmin[9 as i32]]; p32[rmin[9 as i32]];
    p32[dmin[0 - 2147483647 - 1]]; p32[rmin[0 - 2147483647 - 1]];
    p32[dm[0 - 2147483647 - 1]]; p32[dm[5]]; p32[rm[0 - 2147483647 - 1]]; p32[rm[5]];
    io::print["\n"];
}
