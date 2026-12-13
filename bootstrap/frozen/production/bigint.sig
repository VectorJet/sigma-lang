// compiler/production/bigint.sig — arbitrary-precision integers for compile-time
// execution (book 21.1: CTV_Int is exact at any width, "the bc engine").
//
// A bigint is [sign (0 / 1), used limbs, capacity, limbs...]: base 2^16
// limbs, least significant first, one per qword, so every product and sum
// stays well inside the seed's signed 64-bit arithmetic. Values are
// immutable once returned; the arena reclaims nothing.

declare op[bigint_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

const[int][BI_BASE] = 65536;
const[int][BI_MASK] = 65535;
const[int][BI_MAXLIMBS] = 65536;   // about a million bits

declare func[bi_alloc(cap[int])] return[ptr] {
    mut expr[c] = cap;
    if[c < 1] {
        op set[c] = 1;
    };
    expr[b] = fe_alloc[24 + c * 8];
    op set[qword[b]] = 0;
    op set[qword[b + 8]] = 0;
    op set[qword[b + 16]] = c;
    return b;
}

declare func[bi_limb(b[ptr], i[int])] return[int] {
    if[i >= qword[b + 8]] {
        return 0;
    };
    return qword[b + 24 + i * 8];
}

declare func[bi_set_limb(b[ptr], i[int], v[int])] return[void] {
    op set[qword[b + 24 + i * 8]] = v;
}

// drop leading zero limbs; zero is never negative
declare func[bi_norm(b[ptr])] return[ptr] {
    mut expr[n] = qword[b + 8];
    limit[][n > 0 && qword[b + 24 + (n - 1) * 8] == 0][n -= 1] {
    };
    op set[qword[b + 8]] = n;
    if[n == 0] {
        op set[qword[b]] = 0;
    };
    return b;
}

declare func[bi_from(v[int])] return[ptr] {
    expr[b] = bi_alloc[5];
    mut expr[x] = v;
    mut expr[i] = 0;
    if[v < 0] {
        op set[qword[b]] = 1;
    };
    limit[][x != 0][i += 1] {
        mut expr[d] = x % BI_BASE;
        if[d < 0] {
            op set[d] = 0 - d;
        };
        eval bi_set_limb[b, i, d];
        op set[x] = x / BI_BASE;
    };
    op set[qword[b + 8]] = i;
    return bi_norm[b];
}

declare func[bi_is_zero(a[ptr])] return[int] {
    if[qword[a + 8] == 0] {
        return 1;
    };
    return 0;
}

declare func[bi_neg(a[ptr])] return[ptr] {
    expr[n] = qword[a + 8];
    expr[b] = bi_alloc[n];
    eval fe_copy[b + 24, a + 24, n * 8];
    op set[qword[b + 8]] = n;
    if[n != 0] {
        op set[qword[b]] = 1 - qword[a];
    };
    return b;
}

// |a| vs |b|: -1, 0, 1
declare func[bi_cmp_mag(a[ptr], b[ptr])] return[int] {
    expr[na] = qword[a + 8];
    expr[nb] = qword[b + 8];
    if[na != nb] {
        if[na < nb] {
            return 0 - 1;
        };
        return 1;
    };
    mut expr[i] = na - 1;
    limit[][i >= 0][i -= 1] {
        expr[x] = bi_limb[a, i];
        expr[y] = bi_limb[b, i];
        if[x != y] {
            if[x < y] {
                return 0 - 1;
            };
            return 1;
        };
    };
    return 0;
}

declare func[bi_cmp(a[ptr], b[ptr])] return[int] {
    expr[sa] = qword[a];
    expr[sb] = qword[b];
    if[sa != sb] {
        if[sa == 1] {
            return 0 - 1;
        };
        return 1;
    };
    expr[m] = bi_cmp_mag[a, b];
    if[sa == 1] {
        return 0 - m;
    };
    return m;
}

declare func[bi_add_mag(a[ptr], b[ptr])] return[ptr] {
    mut expr[n] = qword[a + 8];
    if[qword[b + 8] > n] {
        op set[n] = qword[b + 8];
    };
    expr[r] = bi_alloc[n + 1];
    mut expr[carry] = 0;
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        expr[s] = bi_limb[a, i] + bi_limb[b, i] + carry;
        eval bi_set_limb[r, i, s & BI_MASK];
        op set[carry] = s >> 16;
    };
    eval bi_set_limb[r, n, carry];
    op set[qword[r + 8]] = n + 1;
    return bi_norm[r];
}

// |a| - |b| with |a| >= |b|
declare func[bi_sub_mag(a[ptr], b[ptr])] return[ptr] {
    expr[n] = qword[a + 8];
    expr[r] = bi_alloc[n];
    mut expr[borrow] = 0;
    mut expr[i] = 0;
    limit[][i < n][i += 1] {
        mut expr[d] = bi_limb[a, i] - bi_limb[b, i] - borrow;
        if[d < 0] {
            op set[d] += BI_BASE;
            op set[borrow] = 1;
        } else {
            op set[borrow] = 0;
        };
        eval bi_set_limb[r, i, d];
    };
    op set[qword[r + 8]] = n;
    return bi_norm[r];
}

declare func[bi_with_sign(r[ptr], s[int])] return[ptr] {
    if[qword[r + 8] != 0] {
        op set[qword[r]] = s;
    };
    return r;
}

declare func[bi_add(a[ptr], b[ptr])] return[ptr] {
    if[qword[a] == qword[b]] {
        return bi_with_sign[bi_add_mag[a, b], qword[a]];
    };
    expr[m] = bi_cmp_mag[a, b];
    if[m == 0] {
        return bi_from[0];
    };
    if[m > 0] {
        return bi_with_sign[bi_sub_mag[a, b], qword[a]];
    };
    return bi_with_sign[bi_sub_mag[b, a], qword[b]];
}

declare func[bi_sub(a[ptr], b[ptr])] return[ptr] {
    return bi_add[a, bi_neg[b]];
}

declare func[bi_mul(a[ptr], b[ptr])] return[ptr] {
    expr[na] = qword[a + 8];
    expr[nb] = qword[b + 8];
    if[na == 0 || nb == 0] {
        return bi_from[0];
    };
    expr[r] = bi_alloc[na + nb];
    op set[qword[r + 8]] = na + nb;
    mut expr[i] = 0;
    limit[][i < na][i += 1] {
        mut expr[carry] = 0;
        expr[x] = bi_limb[a, i];
        mut expr[j] = 0;
        limit[][j < nb][j += 1] {
            expr[t] = qword[r + 24 + (i + j) * 8] + x * bi_limb[b, j] + carry;
            op set[qword[r + 24 + (i + j) * 8]] = t & BI_MASK;
            op set[carry] = t >> 16;
        };
        mut expr[k] = i + nb;
        limit[][carry != 0][k += 1] {
            expr[t2] = qword[r + 24 + k * 8] + carry;
            op set[qword[r + 24 + k * 8]] = t2 & BI_MASK;
            op set[carry] = t2 >> 16;
        };
    };
    if[qword[a] != qword[b]] {
        op set[qword[r]] = 1;
    };
    return bi_norm[r];
}

declare func[bi_bits(a[ptr])] return[int] {
    expr[n] = qword[a + 8];
    if[n == 0] {
        return 0;
    };
    mut expr[top] = bi_limb[a, n - 1];
    mut expr[b] = (n - 1) * 16;
    limit[][top != 0][] {
        op set[b] += 1;
        op set[top] = top >> 1;
    };
    return b;
}

declare func[bi_bit(a[ptr], i[int])] return[int] {
    return (bi_limb[a, i / 16] >> (i % 16)) & 1;
}

// magnitude quotient and remainder by shift-and-subtract; the quotient
// truncates toward zero and the remainder takes a's sign (as i64 / and %)
expr[G_bi_rem] = 0;

declare func[bi_divmod(a[ptr], b[ptr])] return[ptr] {
    expr[nbits] = bi_bits[a];
    expr[q] = bi_alloc[qword[a + 8] + 1];
    op set[qword[q + 8]] = qword[a + 8] + 1;
    mut expr[r] = bi_from[0];
    expr[bm] = bi_with_sign[bi_add_mag[b, bi_from[0]], 0];
    mut expr[i] = nbits - 1;
    limit[][i >= 0][i -= 1] {
        op set[r] = bi_add_mag[r, r];
        if[bi_bit[a, i] == 1] {
            op set[r] = bi_add_mag[r, bi_from[1]];
        };
        if[bi_cmp_mag[r, bm] >= 0] {
            op set[r] = bi_sub_mag[r, bm];
            expr[li] = i / 16;
            op set[qword[q + 24 + li * 8]] = qword[q + 24 + li * 8] | (1 << (i % 16));
        };
    };
    eval bi_norm[q];
    if[qword[a] != qword[b]] {
        eval bi_with_sign[q, 1];
    };
    op set[G_bi_rem] = bi_with_sign[r, qword[a]];
    return q;
}

declare func[bi_rem()] return[ptr] {
    return G_bi_rem;
}

// 2^k
declare func[bi_pow2(k[int])] return[ptr] {
    expr[r] = bi_alloc[k / 16 + 1];
    op set[qword[r + 8]] = k / 16 + 1;
    eval bi_set_limb[r, k / 16, 1 << (k % 16)];
    return r;
}

// a * 2^k, and floor(a / 2^k) (as an arithmetic shift does)
declare func[bi_shl(a[ptr], k[int])] return[ptr] {
    return bi_mul[a, bi_pow2[k]];
}

declare func[bi_shr(a[ptr], k[int])] return[ptr] {
    expr[d] = bi_pow2[k];
    expr[q] = bi_divmod[a, d];
    if[qword[a] == 1 && bi_is_zero[G_bi_rem] == 0] {
        return bi_sub[q, bi_from[1]];
    };
    return q;
}

// two's complement over w limbs, for the bitwise operators
declare func[bi_tc(a[ptr], w[int])] return[ptr] {
    if[qword[a] == 0] {
        expr[r] = bi_alloc[w];
        eval fe_copy[r + 24, a + 24, qword[a + 8] * 8];
        op set[qword[r + 8]] = w;
        return r;
    };
    expr[m] = bi_sub_mag[bi_pow2[w * 16], a];
    expr[r2] = bi_alloc[w];
    eval fe_copy[r2 + 24, m + 24, qword[m + 8] * 8];
    op set[qword[r2 + 8]] = w;
    return r2;
}

// op: 1 and, 2 or, 3 xor
declare func[bi_bitwise(a[ptr], b[ptr], o[int])] return[ptr] {
    mut expr[w] = qword[a + 8];
    if[qword[b + 8] > w] {
        op set[w] = qword[b + 8];
    };
    op set[w] += 1;
    expr[x] = bi_tc[a, w];
    expr[y] = bi_tc[b, w];
    expr[r] = bi_alloc[w];
    op set[qword[r + 8]] = w;
    mut expr[i] = 0;
    limit[][i < w][i += 1] {
        expr[p] = bi_limb[x, i];
        expr[q] = bi_limb[y, i];
        mut expr[v] = p ^ q;
        if[o == 1] {
            op set[v] = p & q;
        } elif[o == 2] {
            op set[v] = p | q;
        };
        eval bi_set_limb[r, i, v];
    };
    if[((bi_limb[r, w - 1] >> 15) & 1) == 1] {
        // negative: -(2^(16w) - r)
        eval bi_norm[r];
        return bi_neg[bi_sub_mag[bi_pow2[w * 16], r]];
    };
    return bi_norm[r];
}

// a^e for a small e; 0 when the result would pass BI_MAXLIMBS
declare func[bi_pow(a[ptr], e[int])] return[ptr] {
    mut expr[r] = bi_from[1];
    mut expr[base_v] = a;
    mut expr[k] = e;
    limit[][k > 0][] {
        if[(k & 1) == 1] {
            op set[r] = bi_mul[r, base_v];
            if[qword[r + 8] > BI_MAXLIMBS] {
                return 0;
            };
        };
        op set[k] = k >> 1;
        if[k > 0] {
            op set[base_v] = bi_mul[base_v, base_v];
            if[qword[base_v + 8] > BI_MAXLIMBS] {
                return 0;
            };
        };
    };
    return r;
}

// does a fit an integer of the given width and signedness?
declare func[bi_fits(a[ptr], bits[int], sgn[int])] return[int] {
    if[sgn == 0] {
        if[qword[a] == 1] {
            return 0;
        };
        if[bi_bits[a] <= bits] {
            return 1;
        };
        return 0;
    };
    // -2^(bits-1) <= a < 2^(bits-1)
    if[qword[a] == 0] {
        if[bi_bits[a] <= bits - 1] {
            return 1;
        };
        return 0;
    };
    expr[lim] = bi_pow2[bits - 1];
    if[bi_cmp_mag[a, lim] <= 0] {
        return 1;
    };
    return 0;
}

// the low 64 bits as an i64 (exact when it fits i64 or u64)
declare func[bi_to_i64(a[ptr])] return[int] {
    mut expr[v] = 0;
    mut expr[i] = 3;
    limit[][i >= 0][i -= 1] {
        op set[v] = (v << 16) | bi_limb[a, i];
    };
    if[qword[a] == 1] {
        return 0 - v;
    };
    return v;
}

// a / small and a % small for 0 < small < 2^16, on the magnitude
declare func[bi_divsmall(a[ptr], d[int])] return[ptr] {
    expr[n] = qword[a + 8];
    expr[q] = bi_alloc[n];
    op set[qword[q + 8]] = n;
    mut expr[rem] = 0;
    mut expr[i] = n - 1;
    limit[][i >= 0][i -= 1] {
        expr[cur] = rem * BI_BASE + bi_limb[a, i];
        eval bi_set_limb[q, i, cur / d];
        op set[rem] = cur % d;
    };
    op set[G_bi_rem] = bi_from[rem];
    return bi_norm[q];
}

// decimal text, with a leading '-' when negative
declare func[bi_text(a[ptr])] return[ptr] {
    if[qword[a + 8] == 0] {
        return "0";
    };
    expr[digits] = buf_new[qword[a + 8] * 5 + 4];
    mut expr[x] = a;
    limit[][qword[x + 8] != 0][] {
        op set[x] = bi_divsmall[x, 10];
        eval buf_byte[digits, 48 + bi_limb[G_bi_rem, 0]];
    };
    expr[out] = buf_new[buf_len[digits] + 2];
    if[qword[a] == 1] {
        eval buf_byte[out, 45];
    };
    mut expr[i] = buf_len[digits] - 1;
    limit[][i >= 0][i -= 1] {
        eval buf_byte[out, deref[buf_data[digits] + i]];
    };
    return buf_cstr_copy[out];
}

// a literal's value: decimal, 0x, 0b, 0o, with '_' separators
declare func[bi_parse(p[ptr], n[int])] return[ptr] {
    mut expr[k] = 0;
    mut expr[radix] = 10;
    if[n > 2 && deref[p] == 48 && (deref[p + 1] == 120 || deref[p + 1] == 88)] {
        op set[radix] = 16;
        op set[k] = 2;
    } elif[n > 2 && deref[p] == 48 && (deref[p + 1] == 98 || deref[p + 1] == 66)] {
        op set[radix] = 2;
        op set[k] = 2;
    } elif[n > 2 && deref[p] == 48 && (deref[p + 1] == 111 || deref[p + 1] == 79)] {
        op set[radix] = 8;
        op set[k] = 2;
    };
    mut expr[r] = bi_from[0];
    expr[rb] = bi_from[radix];
    limit[][k < n][k += 1] {
        expr[c] = deref[p + k];
        mut expr[d] = 0 - 1;
        if[c >= 48 && c <= 57] {
            op set[d] = c - 48;
        } elif[c >= 97 && c <= 102] {
            op set[d] = c - 87;
        } elif[c >= 65 && c <= 70] {
            op set[d] = c - 55;
        };
        if[d >= 0 && d < radix] {
            op set[r] = bi_add[bi_mul[r, rb], bi_from[d]];
        };
    };
    return r;
}
