/*
 * core/bigfloat — a big integer brought down to what rounds to the same float.
 */

use[bi_bits, bi_cmp, bi_shl, bi_shr, bi_to_i64, bi_with_sign from bigint];

mut G_bi_exp: i64 = 0;

// the power of two of the last bi_round
export func bi_exp[] return[i64] {
    return G_bi_exp;
}

// |a| as r * 2^bi_exp with r < 2^62; the last bit of r is set when bits were
// lost, so that r rounds to a float as a itself would
export func bi_round[a: i64] return[i64] {
    expr m       = bi_with_sign[a, 0];
    expr over_   = bi_bits[m] -% 62;
    set G_bi_exp = 0;
    if[over_ <= 0] {
        return bi_to_i64[m];
    };
    expr top     = bi_shr[m, over_];
    set G_bi_exp = over_;
    if[bi_cmp[bi_shl[top, over_], m] != 0] {
        return bi_to_i64[top] | 1;
    };
    return bi_to_i64[top];
}
