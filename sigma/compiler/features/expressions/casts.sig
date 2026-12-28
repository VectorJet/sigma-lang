/*
 * features/expressions/casts — the range checks of x as T, for integers (book 7.3).
 *
 * R013 when the value does not fit the target; no check at all when the
 * expression alone shows that it does: s.len, x & 63, (x >> 40) as i64.
 * sigil's range analysis proves more, from the branches around a cast, but
 * only after it has decided what to inline, where every check has a price.
 */

use[
    AK_LEN,
    AK_SIZEOF,
    SK_CONST,
    TY_BOOL,
    TY_CHAR,
    TY_INT,
    T_AMP,
    T_PERCENT,
    T_PIPE,
    T_PLUS,
    T_PLUSW,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARW,
    T_XOR,
    from defs
];
use[N_APPLY, N_AS, N_BINARY, N_IDENT, N_INT, N_MEMBER from syntax];
use[node_a, node_b, node_binding, node_e, node_f, node_kind, node_ty from node];
use[as_ty from records];
use[ty_bits, ty_signed from sigma::compiler::infrastructure::types::database];
use[lit_int_value, lit_is_wide from sigma::compiler::core::hooks];
use[check_trap, e, ei, ety, ev, i2, iconv, imm, ln from sigma::compiler::infrastructure::sigil::emit];
use[as_operand, binary_lhs, binary_operator, binary_rhs from sigma::compiler::features::expressions::ast];

// the bits of an integer, char or bool as `as` sees it
export func int_view_bits[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_CHAR] {
            return 32;
        };
        if[k == TY_BOOL] {
            return 1;
        };
        return ty_bits[t];
    };
}

// bits_used of a value that may be below 0
const ANY: i64 = 1 << 20;

// how deep in an expression bits_used looks
const DEPTH: i64 = 12;

func max_of[a: i64, b: i64] return[i64] {
    if[a > b] { return a; };
    return b;
}

func min_of[a: i64, b: i64] return[i64] {
    if[a < b] { return a; };
    return b;
}

// the least k with v < 2^k, for v >= 0
func bit_length[v: i64] return[i64] {
    mut k: i64 = 0;
    limit[k < 63 && (v >> k) != 0][k +%= 1] {};
    return k;
}

// what the literal or known constant n is worth, or -1: also when it is below
// 0 or has 64 bits or more
func small_const[n: i64] return[i64] {
    if[node_kind[n] == N_INT] {
        if[lit_is_wide[node_a[n], node_b[n]] == 1] { return 0 -% 1; };
        expr v = lit_int_value[node_a[n], node_b[n]];
        if[v < 0] { return 0 -% 1; };
        return v;
    };
    if[node_kind[n] == N_IDENT && node_e[n] != 0] {
        expr s = node_binding[n];
        if[s.kind == SK_CONST && s.known == 1 && s.value >= 0 && as_ty[node_ty[n]].kind == TY_INT && ty_bits[node_ty[n]] <= 64] {
            return s.value;
        };
    };
    return 0 -% 1;
}

// a k such that 0 <= n < 2^k by the look of the expression n, ANY when it may
// be below 0. Never too small; the type's own bits when nothing better is known.
func bits_used[n: i64, depth: i64] return[i64] {
    expr t = node_ty[n];
    expr k = node_kind[n];
    if[as_ty[t].kind == TY_BOOL || as_ty[t].kind == TY_CHAR] { return int_view_bits[t]; };
    if[as_ty[t].kind != TY_INT] { return ANY; };
    mut width: i64 = ty_bits[t];
    if[ty_signed[t] == 1] { set width = ANY; };
    // a length or a size: as many bytes could not be in memory
    if[(k == N_MEMBER && node_f[n] == AK_LEN) || (k == N_APPLY && node_f[n] == AK_SIZEOF)] {
        return min_of[width, 63];
    };
    expr c = small_const[n];
    if[c >= 0] { return bit_length[c]; };
    if[depth == 0 || node_f[n] != 0] { return width; };
    if[k == N_AS] { return min_of[width, bits_of_cast[n, t, depth]]; };
    if[k != N_BINARY] { return width; };
    expr a = bits_used[binary_lhs[n], depth -% 1];
    expr b = bits_used[binary_rhs[n], depth -% 1];
    expr r = bits_of_op[binary_operator[n], a, b, small_const[binary_rhs[n]]];
    // more than the type holds: it may have wrapped
    if[r > ty_bits[t] -% ty_signed[t]] { return width; };
    return r;
}

// bits_used of a OP b, from those of a and b; by is b when it is a constant
func bits_of_op[o: i64, a: i64, b: i64, by: i64] return[i64] {
    if[o == T_AMP] { return min_of[a, b]; };
    if[a == ANY || b == ANY] { return ANY; };
    if[o == T_PIPE || o == T_XOR] { return max_of[a, b]; };
    if[o == T_PLUS || o == T_PLUSW] { return max_of[a, b] +% 1; };
    if[o == T_STAR || o == T_STARW] { return a +% b; };
    if[o == T_SLASH] { return a; };
    if[o == T_PERCENT] { return min_of[a, b]; };
    if[o == T_SHR && by >= 0 && by < 64] { return max_of[a -% by, 0]; };
    if[o == T_SHL && by >= 0 && by < 64] { return a +% by; };
    return ANY;
}

// bits_used of the cast n to t: what it is made from, when that fits
func bits_of_cast[n: i64, t: i64, depth: i64] return[i64] {
    expr a = bits_used[as_operand[n], depth -% 1];
    if[a > ty_bits[t] -% ty_signed[t]] { return ANY; };
    return a;
}

// 1 when the expression n shows that its value fits the integer type target
export func cast_fits[n: i64, target: i64] return[i64] {
    return (bits_used[n, DEPTH] <= int_view_bits[target] -% ty_signed[target]) as i64;
}

// R013 unless v, of type st wider than 64 bits, fits target: chk range compares
// no more than 64. A shift leaves the bits target has no room for, its own sign
// bit among them, and those are all 0, or all 1 below 0 when both are signed.
export func check_wide_range[st: i64, v: i64, target: i64] {
    expr signed     = ty_signed[target];
    expr sign_at    = int_view_bits[st] -% 1;
    mut shift: cstr = "shr";
    mut room: i64   = int_view_bits[target] -% signed;
    mut rest: i64   = 0;
    if[ty_signed[st] == 1] { set shift = "sar"; };
    if[room > sign_at] { set room = sign_at; };
    expr cut = i2[shift, st, v, imm[st, room]];
    if[signed == 1 && ty_signed[st] == 1] {
        set rest = i2[shift, st, v, imm[st, sign_at]];
    } else {
        set rest = imm[st, 0];
    };
    check_trap[i2["cne", st, cut, rest], "__panic_range"];
}

// R013 for a change of sign that takes no bits away, from st to target: signed
// to unsigned v must not be below 0, unsigned to signed not reach the sign bit,
// which is to be below 0 as the target. One test of the top bit does for both.
export func check_sign_change[st: i64, v: i64, target: i64] {
    mut signed: i64 = st;
    mut same: i64   = v;
    if[int_view_bits[st] > 64] {
        check_wide_range[st, v, target];
        return;
    };
    if[ty_signed[st] == 0] {
        set signed = target;
        set same   = iconv["bitcast", st, v, target];
    };
    ln[];
    e["chk range "];
    ety[signed];
    e[" "];
    ev[same];
    // the greatest value of signed: the bounds are read as its type
    e[", i64 0, i64 "];
    ei[(1 << (int_view_bits[signed] -% 1)) -% 1];
    e["\n"];
}
