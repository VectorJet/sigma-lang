// libsig core: types, errors, integers and math.
// expect-out: ok
use[std::io];
use[std::core::types];
use[std::core::errors];
use[std::core::integers];
use[std::core::math];
use[std::core::order];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func main[] {
    // ---- types ----
    check[types::I64_MAX +% 1 == types::I64_MIN && types::I64_MAX > 0, "i64 max"];
    check[types::I64_MIN == 0 - types::I64_MAX - 1, "i64 min"];
    check[types::I32_MIN == 0 - 2147483648 && types::U32_MAX == 4294967295, "32 bit"];
    check[types::u64_max[] +% 1 == 0 && types::u64_max[] > 1, "u64 max"];
    check[types::MIB == 1024 * types::KIB && types::GIB == 1024 * types::MIB, "sizes"];
    check[types::ordering_value[types::ordering_of[1, 2]] == 0 - 1, "less"];
    check[types::ordering_value[types::ordering_of[2, 2]] == 0, "equal"];
    check[types::ordering_value[types::ordering_of[3, 2]] == 1, "greater"];
    check[types::ordering_value[types::ordering_of[types::u64_max[], 1]] == 1, "u64 order"];
    check[types::ordering_value[types::ordering_of[0.5, 0.25]] == 1, "f64 order"];
    check[types::ordering_value[types::reverse_ordering[types::Ordering.Less]] == 1, "reverse"];
    expr r = types::span_new[3, 8];
    check[r.len[] == 5 && r.contains[3] && !r.contains[8] && !r.is_empty[], "span"];
    check[types::span_new[5, 5].is_empty[] && types::span_new[9, 2].len[] == 0, "empty span"];

    // ---- errors ----
    check[errors::describe[errors::CoreError.OutOfMemory].len > 0, "describe"];
    check[errors::is_errno_result[0 - 12] && !errors::is_errno_result[0 - 5000] && !errors::is_errno_result[7], "is_errno"];
    check[errors::errno_of[0 - 2] == 2 && errors::errno_of[100] == 0, "errno_of"];
    match errors::check_syscall[0 - 12] {
        Ok[v] => { check[false, "syscall err"]; },
        Err[e] => { check[errors::describe[e].len == "out of memory".len, "ENOMEM -> OutOfMemory"]; },
    };
    match errors::check_syscall[0 - 2] {
        Ok[v] => { check[false, "syscall err2"]; },
        Err[e] => { check[errors::describe[e].len == "not found".len, "ENOENT -> NotFound"]; },
    };
    match errors::check_syscall[42] { Ok[v] => { check[v == 42, "syscall ok"]; }, Err[e] => { check[false, "syscall ok err"]; }, };
    errors::require[true, "never"];

    // ---- integers: overflow ----
    expr mx = types::I64_MAX;
    expr mn = types::I64_MIN;
    check[integers::add_overflows[mx, 1] && !integers::add_overflows[mx, 0] && integers::add_overflows[mn, 0 - 1], "add_overflows"];
    check[integers::sub_overflows[mn, 1] && !integers::sub_overflows[mn, 0 - 1] && integers::sub_overflows[mx, 0 - 1], "sub_overflows"];
    check[integers::mul_overflows[mx, 2] && integers::mul_overflows[mn, 0 - 1] && !integers::mul_overflows[3037000499, 3037000499] && integers::mul_overflows[3037000500, 3037000500], "mul_overflows"];
    check[!integers::mul_overflows[mn, 1] && !integers::mul_overflows[0, mn], "mul edge"];
    match integers::add_checked[mx, 1] { Ok[v] => { check[false, "add ok"]; }, Err[e] => {}, };
    match integers::add_checked[40, 2] { Ok[v] => { check[v == 42, "add 42"]; }, Err[e] => { check[false, "add err"]; }, };
    match integers::mul_checked[mn, 2] { Ok[v] => { check[false, "mul ok"]; }, Err[e] => {}, };
    match integers::sub_checked[5, 7] { Ok[v] => { check[v == 0 - 2, "sub"]; }, Err[e] => { check[false, "sub err"]; }, };
    check[integers::sat_add[mx, 5] == mx && integers::sat_add[mn, 0 - 5] == mn && integers::sat_add[1, 2] == 3, "sat_add"];
    check[integers::sat_sub[mn, 1] == mn && integers::sat_sub[mx, 0 - 1] == mx, "sat_sub"];
    check[integers::sat_mul[mx, 2] == mx && integers::sat_mul[mx, 0 - 2] == mn && integers::sat_mul[6, 7] == 42, "sat_mul"];

    // ---- integers: sign, division ----
    check[order::min[3, 4] == 3 && order::max[3, 4] == 4 && order::clamp[9, 0, 5] == 5 && order::clamp[0 - 9, 0, 5] == 0 && order::clamp[3, 0, 5] == 3, "min/max/clamp"];
    check[integers::sign[0 - 9] == 0 - 1 && integers::sign[0] == 0 && integers::sign[9] == 1, "sign"];
    check[integers::unsigned_abs[mn] == ((1 as u64) << 63) && integers::unsigned_abs[0 - 5] == 5, "unsigned_abs"];
    check[integers::abs_diff[mn, mx] == types::u64_max[] && integers::abs_diff[3, 10] == 7 && integers::abs_diff[10, 3] == 7, "abs_diff"];
    check[integers::div_floor[7, 2] == 3 && integers::div_floor[0 - 7, 2] == 0 - 4 && integers::div_floor[7, 0 - 2] == 0 - 4 && integers::div_floor[0 - 7, 0 - 2] == 3, "div_floor"];
    check[integers::mod_floor[7, 3] == 1 && integers::mod_floor[0 - 7, 3] == 2 && integers::mod_floor[7, 0 - 3] == 0 - 2 && integers::mod_floor[6, 3] == 0, "mod_floor"];
    check[integers::div_ceil[7, 2] == 4 && integers::div_ceil[0 - 7, 2] == 0 - 3 && integers::div_ceil[8, 2] == 4 && integers::div_ceil[0 - 7, 0 - 2] == 4, "div_ceil"];

    // ---- integers: bits ----
    expr one: u64 = 1;
    check[integers::popcount[0] == 0 && integers::popcount[255] == 8 && integers::popcount[types::u64_max[]] == 64, "popcount"];
    check[integers::ctz[0] == 64 && integers::ctz[8] == 3 && integers::ctz[one << 63] == 63, "ctz"];
    check[integers::clz[0] == 64 && integers::clz[1] == 63 && integers::clz[one << 63] == 0, "clz"];
    check[integers::bit_length[0] == 0 && integers::bit_length[255] == 8 && integers::bit_length[256] == 9, "bit_length"];
    check[integers::rotl[one << 63, 1] == 1 && integers::rotr[1, 1] == (one << 63) && integers::rotl[5, 0] == 5 && integers::rotl[5, 64] == 5, "rotate"];
    check[integers::bswap64[0x0102030405060708] == 0x0807060504030201, "bswap64"];
    check[integers::reverse_bits[1] == (one << 63) && integers::reverse_bits[6] == (3 as u64) << 61, "reverse_bits"];
    check[integers::mul_hi[one << 63, 4] == 2 && integers::mul_hi[3, 4] == 0 && integers::mul_hi[types::u64_max[], types::u64_max[]] == types::u64_max[] - 1, "mul_hi"];

    // ---- integers: number theory ----
    check[integers::gcd[12, 18] == 6 && integers::gcd[0 - 12, 18] == 6 && integers::gcd[0, 7] == 7 && integers::gcd[0, 0] == 0, "gcd"];
    match integers::pow_checked[2, 62] { Ok[v] => { check[v == 4611686018427387904, "2^62"]; }, Err[e] => { check[false, "pow err"]; }, };
    match integers::pow_checked[2, 63] { Ok[v] => { check[false, "2^63 ok"]; }, Err[e] => {}, };
    match integers::pow_checked[7, 0] { Ok[v] => { check[v == 1, "x^0"]; }, Err[e] => { check[false, "x^0 err"]; }, };
    match integers::pow_checked[2, 0 - 1] { Ok[v] => { check[false, "neg power ok"]; }, Err[e] => {}, };
    check[integers::isqrt[0] == 0 && integers::isqrt[15] == 3 && integers::isqrt[16] == 4 && integers::isqrt[1000000] == 1000 && integers::isqrt[mx] == 3037000499, "isqrt"];
    check[integers::log10_floor[1] == 0 && integers::log10_floor[999] == 2 && integers::log10_floor[1000] == 3 && integers::log10_floor[0] == 0 - 1, "log10_floor"];

    // ---- math ----
    check[math::is_nan[math::nan[]] && !math::is_nan[1.0] && !math::is_finite[math::nan[]], "nan"];
    check[math::is_inf[math::inf[]] && math::is_inf[0.0 - math::inf[]] && !math::is_inf[1.0e300] && !math::is_finite[math::inf[]] && math::is_finite[1.5], "inf"];
    check[math::signbit[0.0 - 0.0] == false || math::signbit[0.0 - 1.0], "signbit"];
    check[math::signbit[0.0 - 2.5] && !math::signbit[2.5], "signbit2"];
    check[math::abs[0.0 - 3.5] == 3.5 && math::copysign[2.0, 0.0 - 1.0] == 0.0 - 2.0 && math::copysign[0.0 - 2.0, 1.0] == 2.0, "abs/copysign"];
    check[math::sign[0.0 - 4.0] == 0.0 - 1.0 && math::sign[4.0] == 1.0 && math::sign[0.0] == 0.0, "sign"];
    check[math::trunc[2.7] == 2.0 && math::trunc[0.0 - 2.7] == 0.0 - 2.0, "trunc"];
    check[math::floor[2.7] == 2.0 && math::floor[0.0 - 2.2] == 0.0 - 3.0 && math::floor[5.0] == 5.0, "floor"];
    check[math::ceil[2.2] == 3.0 && math::ceil[0.0 - 2.7] == 0.0 - 2.0 && math::ceil[5.0] == 5.0, "ceil"];
    check[math::round[2.5] == 3.0 && math::round[0.0 - 2.5] == 0.0 - 3.0 && math::round[2.4] == 2.0 && math::round[0.49999999999999994] == 0.0, "round"];
    check[math::floor[1.0e300] == 1.0e300 && math::is_nan[math::floor[math::nan[]]] && math::ceil[math::inf[]] == math::inf[], "rounding passthrough"];
    check[math::fract[2.75] == 0.75 && math::rem[7.5, 2.0] == 1.5 && math::rem[0.0 - 7.5, 2.0] == 0.0 - 1.5, "fract/rem"];
    check[order::min[1.0, 2.0] == 1.0 && order::max[1.0, 2.0] == 2.0 && order::min[math::nan[], 3.0] == 3.0 && order::max[4.0, math::nan[]] == 4.0, "min/max nan"];
    check[order::clamp[9.0, 0.0, 5.0] == 5.0 && order::clamp[0.0 - 1.0, 0.0, 5.0] == 0.0 && order::clamp[2.0, 0.0, 5.0] == 2.0, "clamp"];
    check[math::lerp[10.0, 20.0, 0.25] == 12.5 && math::lerp[0.0, 8.0, 1.0] == 8.0, "lerp"];
    check[math::approx_eq[0.1 + 0.2, 0.3, 1.0e-12] && !math::approx_eq[1.0, 1.1, 1.0e-3], "approx_eq"];
    check[math::EPSILON > 0.0 && 1.0 + math::EPSILON > 1.0 && 1.0 + math::EPSILON / 2.0 == 1.0, "epsilon"];
    check[math::to_i64_saturating[3.9] == 3 && math::to_i64_saturating[0.0 - 3.9] == 0 - 3 && math::to_i64_saturating[1.0e30] == mx && math::to_i64_saturating[0.0 - 1.0e30] == mn && math::to_i64_saturating[math::nan[]] == 0, "to_i64"];
    io::out["ok\n"];
}
