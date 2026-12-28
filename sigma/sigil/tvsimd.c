#include "all.h"
#include "tv.h"

/* The 128-bit SIMD ops of ops.h (qld .. qdivd) for the evaluator of
 * SIGIL_VALIDATE (tveval.c). A vector temp holds 16 bytes, little-endian
 * lanes, in s->vec; the 32-byte (AVX2 y*) ops give no verdict. */

typedef union V V;
union V {
	uchar b[16];
	uint16_t h[8];
	uint32_t w[4];
	uint64_t l[2];
	float s[4];
	double d[2];
};

/* the vector of a reference; 0 when it is not one */
static int
vget(St *s, Ref r, V *v, int *poi)
{
	if (rtype(r) != RTmp || r.val < Tmp0 || !s->isv[r.val])
		return 0;
	memcpy(v->b, s->vec[r.val], 16);
	*poi |= s->poi[r.val];
	return 1;
}

static int
vset(St *s, Ref to, V *v, int poi)
{
	if (rtype(to) != RTmp || to.val < Tmp0) {
		tv_bail(s, "result");
		return 1;
	}
	memcpy(s->vec[to.val], v->b, 16);
	s->isv[to.val] = 1;
	s->poi[to.val] = poi;
	s->val[to.val] = 0;
	return 0;
}

int
tv_qcopy(St *s, Ref to, Ref from)
{
	V v;
	int p;

	p = 0;
	if (!vget(s, from, &v, &p))
		return 0;
	return vset(s, to, &v, p) ? 1 : 2;
}

/* a lane-wise integer op on lanes of n bytes */
static uint64_t
lane(V *v, int n, int k)
{
	switch (n) {
	case 1: return v->b[k];
	case 2: return v->h[k];
	case 4: return v->w[k];
	default: return v->l[k];
	}
}

static void
setlane(V *v, int n, int k, uint64_t x)
{
	switch (n) {
	case 1: v->b[k] = x; break;
	case 2: v->h[k] = x; break;
	case 4: v->w[k] = x; break;
	default: v->l[k] = x; break;
	}
}

static int64_t
sext(uint64_t x, int n)
{
	return n == 8 ? (int64_t)x : (int64_t)(x << (64 - 8*n)) >> (64 - 8*n);
}

static uint64_t
ones(int n)
{
	return n == 8 ? ~0ull : (1ull << 8*n) - 1;
}

int
tv_qop(St *s, Ins *i)
{
	V a, b, r;
	uint64_t x, y, addr;
	int op, pa, pb, n, k, m, sh;

	op = i->op;
	pa = pb = 0;
	memset(&a, 0, sizeof a);
	memset(&b, 0, sizeof b);
	memset(&r, 0, sizeof r);
	if (s->fn->ymm) {
		tv_bail(s, "ymm");
		return 1;
	}
	switch (op) {
	case Oqld:
		addr = tv_ref(s, i->arg[0], &pa);
		if (pa) {
			tv_bail(s, "load from an undefined address");
			return 1;
		}
		r.l[0] = tv_mload(s, addr, 8, &pb);
		r.l[1] = tv_mload(s, addr + 8, 8, &pb);
		return vset(s, i->to, &r, pb);
	case Oqst:
		addr = tv_ref(s, i->arg[1], &pb);
		if (pb || !vget(s, i->arg[0], &a, &pa)) {
			tv_bail(s, pb ? "store to an undefined address" : "vector");
			return 1;
		}
		if (pa) {  /* undefined lanes: forget the bytes */
			for (k = 0; k < 16; k++)
				tv_mstore(s, addr + k, tv_mix(addr + k, 0x5a), 1);
			return 0;
		}
		tv_mstore(s, addr, a.l[0], 8);
		tv_mstore(s, addr + 8, a.l[1], 8);
		return 0;
	case Oqsplatb: case Oqsplath: case Oqsplatw: case Oqsplatl:
	case Oqsplats: case Oqsplatd:
		x = tv_ref(s, i->arg[0], &pa);
		n = (int[]){1, 2, 4, 8, 4, 8}[op - Oqsplatb];
		for (k = 0; k < 16 / n; k++)
			setlane(&r, n, k, x);
		return vset(s, i->to, &r, pa);
	}
	/* the rest read one or two vectors */
	if (!vget(s, i->arg[0], &a, &pa)) {
		tv_bail(s, "vector");
		return 1;
	}
	switch (op) {
	case Oqextb: case Oqexth: case Oqextw: case Oqextl:
	case Oqexts: case Oqextd:
		n = (int[]){1, 2, 4, 8, 4, 8}[op - Oqextb];
		k = tv_ref(s, i->arg[1], &pb);
		if (pb || k < 0 || k >= 16 / n) {
			tv_bail(s, "lane");
			return 1;
		}
		x = lane(&a, n, k);
		goto scalar;
	case Oqmovmsk:
		for (x = 0, k = 0; k < 16; k++)
			x |= (uint64_t)(a.b[k] >> 7) << k;
		goto scalar;
	case Oqmaxv: case Oqminv:
		x = a.b[0];
		for (k = 1; k < 16; k++)
			if (op == Oqmaxv ? a.b[k] > x : a.b[k] < x)
				x = a.b[k];
		goto scalar;
	case Oqnot:
		r.l[0] = ~a.l[0];
		r.l[1] = ~a.l[1];
		return vset(s, i->to, &r, pa);
	case Oqsumd:
		r.d[0] = a.d[0] + a.d[1];
		x = r.l[0];
		goto scalar;
	case Oqmuled:
		b.l[0] = tv_ref(s, i->arg[1], &pb);
		r.d[0] = a.d[0] * b.d[0];
		r.d[1] = a.d[1] * b.d[0];
		return vset(s, i->to, &r, pa | pb);
	case Oqshuf:
		x = tv_ref(s, i->arg[1], &pb);
		for (k = 0; k < 4; k++)
			r.w[k] = a.w[(x >> 2*k) & 3];
		return vset(s, i->to, &r, pa | pb);
	}
	if (Oqins0 <= op && op <= Oqins15) {
		x = tv_ref(s, i->arg[1], &pb);
		k = op - Oqins0;
		if (k >= 8) {
			tv_bail(s, "lane");
			return 1;
		}
		r = a;
		r.h[k] = x;
		return vset(s, i->to, &r, pa | pb);
	}
	/* shifts by a scalar count */
	switch (op) {
	case Oqshlh: case Oqshlw: case Oqshll:
	case Oqshrh: case Oqshrw: case Oqshrl:
	case Oqsarh: case Oqsarw:
		if (vget(s, i->arg[1], &b, &pb))
			y = b.l[0];
		else
			y = tv_ref(s, i->arg[1], &pb);
		switch (op) {
		case Oqshlh: case Oqshrh: case Oqsarh: n = 2; break;
		case Oqshlw: case Oqshrw: case Oqsarw: n = 4; break;
		default: n = 8;
		}
		for (k = 0; k < 16 / n; k++) {
			x = lane(&a, n, k);
			if (op == Oqsarh || op == Oqsarw)
				x = y >= (uint64_t)8*n ? (uint64_t)(sext(x, n) >> 63)
					: (uint64_t)(sext(x, n) >> y);
			else if (y >= (uint64_t)8*n)
				x = 0;
			else if (op == Oqshlh || op == Oqshlw || op == Oqshll)
				x <<= y;
			else
				x >>= y;
			setlane(&r, n, k, x & ones(n));
		}
		return vset(s, i->to, &r, pa | pb);
	}
	if (!vget(s, i->arg[1], &b, &pb)) {
		tv_bail(s, "vector");
		return 1;
	}
	pa |= pb;
	switch (op) {
	case Oqand: r.l[0] = a.l[0] & b.l[0]; r.l[1] = a.l[1] & b.l[1]; break;
	case Oqor: case Oqsel:
		r.l[0] = a.l[0] | b.l[0]; r.l[1] = a.l[1] | b.l[1]; break;
	case Oqxor: r.l[0] = a.l[0] ^ b.l[0]; r.l[1] = a.l[1] ^ b.l[1]; break;
	case Oqandn: case Oqselb:
		r.l[0] = ~a.l[0] & b.l[0]; r.l[1] = ~a.l[1] & b.l[1]; break;
	case Oqsela: r.l[0] = a.l[0] & b.l[0]; r.l[1] = a.l[1] & b.l[1]; break;
	case Oqunpcklq: r.l[0] = a.l[0]; r.l[1] = b.l[0]; break;
	case Oqadds: case Oqsubs: case Oqmuls: case Oqdivs:
	case Oqceqs: case Oqclts: case Oqcles: case Oqcnes:
		for (k = 0; k < 4; k++) {
			float fa = a.s[k], fb = b.s[k];
			switch (op) {
			case Oqadds: r.s[k] = fa + fb; break;
			case Oqsubs: r.s[k] = fa - fb; break;
			case Oqmuls: r.s[k] = fa * fb; break;
			case Oqdivs: r.s[k] = fa / fb; break;
			case Oqceqs: r.w[k] = fa == fb ? ~0u : 0; break;
			case Oqclts: r.w[k] = fa < fb ? ~0u : 0; break;
			case Oqcles: r.w[k] = fa <= fb ? ~0u : 0; break;
			default: r.w[k] = fa != fb ? ~0u : 0;
			}
		}
		break;
	case Oqaddd: case Oqsubd: case Oqmuld: case Oqdivd:
	case Oqceqd: case Oqcltd: case Oqcled: case Oqcned:
		for (k = 0; k < 2; k++) {
			double da = a.d[k], db = b.d[k];
			switch (op) {
			case Oqaddd: r.d[k] = da + db; break;
			case Oqsubd: r.d[k] = da - db; break;
			case Oqmuld: r.d[k] = da * db; break;
			case Oqdivd: r.d[k] = da / db; break;
			case Oqceqd: r.l[k] = da == db ? ~0ull : 0; break;
			case Oqcltd: r.l[k] = da < db ? ~0ull : 0; break;
			case Oqcled: r.l[k] = da <= db ? ~0ull : 0; break;
			default: r.l[k] = da != db ? ~0ull : 0;
			}
		}
		break;
	case Oqnar16: case Oqnar32: case Oqnar64:
		/* the lanes of a, then of b, each cut to half its width */
		n = op == Oqnar16 ? 2 : op == Oqnar32 ? 4 : 8;
		m = 16 / n;
		for (k = 0; k < m; k++) {
			setlane(&r, n/2, k, lane(&a, n, k) & ones(n/2));
			setlane(&r, n/2, m + k, lane(&b, n, k) & ones(n/2));
		}
		break;
	case Oqzlo8: case Oqzlo16: case Oqzlo32:
	case Oqzhi8: case Oqzhi16: case Oqzhi32:
		/* interleave the low (high) halves of a and b */
		n = (op == Oqzlo8 || op == Oqzhi8) ? 1 : (op == Oqzlo16 || op == Oqzhi16) ? 2 : 4;
		m = 16 / n / 2;
		sh = op >= Oqzhi8 ? m : 0;
		for (k = 0; k < m; k++) {
			setlane(&r, n, 2*k, lane(&a, n, sh + k));
			setlane(&r, n, 2*k + 1, lane(&b, n, sh + k));
		}
		break;
	default:
		n = 0;
		switch (op) {
		case Oqaddb: case Oqsubb: case Oqcmpeqb: case Oqcmpgtb:
		case Oqshlv8: case Oqshrv8: case Oqsarv8: n = 1; break;
		case Oqaddh: case Oqsubh: case Oqmulh: case Oqcmpeqh: case Oqcmpgth:
		case Oqshlv16: case Oqshrv16: case Oqsarv16: n = 2; break;
		case Oqaddw: case Oqsubw: case Oqcmpeqw: case Oqcmpgtw: case Oqmulw:
		case Oqshlv32: case Oqshrv32: case Oqsarv32: n = 4; break;
		case Oqaddl: case Oqsubl: case Oqcmpeql: case Oqcmpgtl:
		case Oqshlv64: case Oqshrv64: case Oqsarv64: n = 8; break;
		}
		if (!n) {
			tv_bail(s, "op");
			return 1;
		}
		for (k = 0; k < 16 / n; k++) {
			x = lane(&a, n, k);
			y = lane(&b, n, k);
			switch (op) {
			case Oqaddb: case Oqaddh: case Oqaddw: case Oqaddl: x += y; break;
			case Oqsubb: case Oqsubh: case Oqsubw: case Oqsubl: x -= y; break;
			case Oqmulh: case Oqmulw: x *= y; break;
			case Oqcmpeqb: case Oqcmpeqh: case Oqcmpeqw: case Oqcmpeql:
				x = x == y ? ~0ull : 0; break;
			case Oqcmpgtb: case Oqcmpgth: case Oqcmpgtw: case Oqcmpgtl:
				x = sext(x, n) > sext(y, n) ? ~0ull : 0; break;
			case Oqshlv8: case Oqshlv16: case Oqshlv32: case Oqshlv64:
				x = (y & (8*n - 1)) == y ? x << y : 0; break;
			case Oqshrv8: case Oqshrv16: case Oqshrv32: case Oqshrv64:
				x = (y & (8*n - 1)) == y ? x >> y : 0; break;
			default:  /* sarv */
				x = (uint64_t)(sext(x, n) >> (y < (uint64_t)8*n ? y : (uint64_t)(8*n - 1)));
			}
			setlane(&r, n, k, x & ones(n));
		}
	}
	return vset(s, i->to, &r, pa);
scalar:
	if (rtype(i->to) != RTmp || i->to.val < Tmp0) {
		tv_bail(s, "result");
		return 1;
	}
	s->val[i->to.val] = tv_norm(i->cls, x);
	s->poi[i->to.val] = pa;
	s->isv[i->to.val] = 0;
	return 0;
}
