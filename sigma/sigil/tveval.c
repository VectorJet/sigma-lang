#include "all.h"
#include "tv.h"
#include <stddef.h>

/* The evaluator of SIGIL_VALIDATE (tv.c says what it compares). Memory:
 * one sparse byte map. A byte nobody wrote reads as a hash of its address,
 * so any pointer an input carries points at fixed contents (small words). Stack memory
 * (alloc) nobody wrote reads as undefined. A call may write any memory but
 * the stack: after it, the bytes outside the stack read as new hashes. */

/* SIGIL_VALIDATE of inline: the callee's kept body, run in place of an
 * opaque call (tv.c sets it) */
Fn *(*tv_callee)(Fn *, Ref);

static int frame(St *, Fn *, uint64_t *, uint64_t *);



uint64_t
tv_mix(uint64_t h, uint64_t x)
{
	h ^= x + 0x9e3779b97f4a7c15ull + (h << 6) + (h >> 2);
	h ^= h >> 29;
	h *= 0xbf58476d1ce4e5b9ull;
	return h ^ (h >> 32);
}

int
tv_isstk(uint64_t a)
{
	return a - STK0 < STKN;
}


void
tv_bail(St *s, char *why)
{
	if (!s->bail) {
		s->bail = 1;
		s->o->none = 1;
		s->o->why = why;
	}
}

/* the run does something undefined: no verdict for the original, a
 * mistake of the pass for its result */
static void
fault(St *s, char *why)
{
	if (!s->bail)
		s->o->fault = 1;
	tv_bail(s, why);
}

int tv_debug = -1;

static void
event(St *s, char *kind, uint64_t h)
{
	s->o->h = tv_mix(s->o->h, tv_mix(h, (uint64_t)(uintptr_t)kind));
	s->o->nev++;
	s->o->last = kind;
	if (tv_debug > 1)
		fprintf(stderr, "tv:   %s %s %016llx\n", s->orig0 ? "after " : "before", kind,
			(unsigned long long)h);
}

static MEnt *
mslot(St *s, uint64_t a, int add)
{
	uint h;

	for (h = (uint)tv_mix(0, a) & (NMem-1);; h = (h+1) & (NMem-1)) {
		if (s->mem[h].used && s->mem[h].a == a)
			return &s->mem[h];
		if (!s->mem[h].used) {
			if (!add)
				return 0;
			if (s->nmem >= NMem/2) {
				tv_bail(s, "memory");
				return 0;
			}
			s->used[s->nmem++] = h;
			s->mem[h].used = 1;
			s->mem[h].a = a;
			return &s->mem[h];
		}
	}
}

/* a byte of memory nobody wrote: words of small values (lengths, counts
 * and indexes read from memory then bound loops that end) */
static uchar
membyte(St *s, uint64_t a)
{
	int d;

	d = tv_databyte(a);
	if (d >= 0)
		return d;
	return (a & 7) ? 0 : (uchar)tv_mix(tv_mix(s->seed, s->epoch), a) & 0x1f;
}

/* A value is undefined byte by byte: *poi gets a mask of its bytes. A word
 * copy of a small aggregate (a tag, padding, a payload) carries the padding
 * along, and the tag is no less defined for it. */
uint64_t
tv_mload(St *s, uint64_t a, int n, int *poi)
{
	uint64_t x;
	MEnt *e;
	int k;

	x = 0;
	for (k = n-1; k >= 0; k--) {
		e = mslot(s, a+k, 0);
		x <<= 8;
		if (tv_isstk(a+k)) {
			/* a call given a stack pointer may have written it:
			 * what it wrote is not known */
			if (e && e->sesc == s->sesc)
				x |= e->v;
			else if (s->sesc)
				tv_bail(s, "escaped stack");
			else
				*poi |= 1 << k;
		} else if (e && e->epoch == s->epoch)
			x |= e->v;
		else
			x |= membyte(s, a+k);
	}
	return x;
}

void
tv_mstore(St *s, uint64_t a, uint64_t x, int n)
{
	MEnt *e;
	int k;

	for (k = 0; k < n; k++) {
		e = mslot(s, a+k, 1);
		if (!e)
			return;
		e->v = (uchar)(x >> 8*k);
		e->epoch = s->epoch;
		e->sesc = s->sesc;
	}
}

/* an undefined byte written at a: a stack byte is undefined again; memory
 * a caller sees holds something made up, alike in both versions */
static void
tv_mundef(St *s, uint64_t a)
{
	MEnt *e;

	if (!tv_isstk(a)) {
		tv_mstore(s, a, tv_mix(a, 0x5a), 1);
		return;
	}
	e = mslot(s, a, 0);
	if (e)
		e->sesc = -1u;
}

/* a hash of every byte outside the stack written and still holding what
 * was written (the stack is left out: a pass may drop a store to a slot
 * nothing reads again, and escapes are not tracked) */
static uint64_t
memhash(St *s)
{
	uint64_t h;
	MEnt *e;
	uint k;

	h = 0;
	for (k = 0; k < s->nmem; k++) {
		e = &s->mem[s->used[k]];
		if (!tv_isstk(e->a) && e->epoch == s->epoch)
			h += tv_mix(e->a, e->v);
	}
	return h;
}

/* a value as an event sees it: where in the stack a pointer points is
 * the pass's choice (coalesce shares slots), so all stack pointers are
 * one value */
static uint64_t
evval(uint64_t x)
{
	return tv_isstk(x) ? STK0 : x;
}

static uint64_t
symaddr(Sym sym)
{
	return tv_symaddr(sym.id, sym.type & SThr);
}

uint64_t
tv_ref(St *s, Ref r, int *poi)
{
	Con *c;

	if (req(r, R))
		return 0;
	switch (rtype(r)) {
	case RTmp:
		if (r.val < Tmp0) {
			tv_bail(s, "register");
			return 0;
		}
		*poi |= s->poi[r.val];
		return s->val[r.val];
	case RCon:
		c = &s->fn->con[r.val];
		if (c->type == CUndef) {
			*poi = 0xff;
			return 0;
		}
		if (c->type == CAddr) {
			/* thread-local: one thread runs, so like a global
			 * (symaddr keeps it apart by its type) */
			return symaddr(c->sym) + c->bits.i;
		}
		return c->bits.i;
	case RInt:
		return rsval(r);
	default:
		if (getenv("SIGIL_TV_DEBUG"))
			fprintf(stderr, "tv: operand kind %d\n", rtype(r));
		tv_bail(s, "operand");
		return 0;
	}
}

uint64_t
tv_norm(int cls, uint64_t x)
{
	return KWIDE(cls) ? x : (uint32_t)x;
}

/* the undefined bytes of a value of class cls */
static int
pnorm(int cls, int p)
{
	return KWIDE(cls) ? p & 0xff : p & 0xf;
}

/* of an operation's result, from those of its operands */
static int
pop(int op, int w, uint64_t a, uint64_t b, int pa, int pb)
{
	int k, q;

	if (!w) {
		pa &= 0xf;
		pb &= 0xf;
	}
	switch (op) {
	case Ocopy: case Oprov: case Ocast:
		return pa;
	case Oextub: return pa & 1;
	case Oextuh: return pa & 3;
	case Oextuw: return pa & 0xf;
	case Oextsb: return pa & 1 ? 0xff : 0;
	case Oextsh: return pa & 3 ? 0xff : 0;
	case Oextsw: return pa & 0xf ? 0xff : 0;
	case Oand:
		/* a zero byte decides */
		for (k = 0; k < 8; k++)
			if ((!(pa >> k & 1) && !(uchar)(a >> 8*k))
			|| (!(pb >> k & 1) && !(uchar)(b >> 8*k)))
				pa &= ~(1 << k), pb &= ~(1 << k);
		return pa | pb;
	case Oor: case Oxor:
		return pa | pb;
	case Oshl: case Oshr:
		if (pb)
			break;
		b &= w ? 63 : 31;
		q = b / 8;
		if (op == Oshl)
			return b % 8 ? pa << q | pa << (q+1) : pa << q;
		return b % 8 ? pa >> q | (q ? pa >> (q-1) : pa << 1) | pa >> (q+1) : pa >> q;
	}
	return pa | pb ? 0xff : 0;
}

static double
asd(uint64_t x) { double d; memcpy(&d, &x, 8); return d; }
static float
ass(uint64_t x) { float f; uint32_t u = x; memcpy(&f, &u, 4); return f; }
static uint64_t
ofd(double d) { uint64_t x; memcpy(&x, &d, 8); return x; }
static uint64_t
ofs(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }

static int
icmp(int c, int w, uint64_t a, uint64_t b)
{
	int64_t sa, sb;

	if (!w) {
		a = (uint32_t)a;
		b = (uint32_t)b;
		sa = (int32_t)a;
		sb = (int32_t)b;
	} else {
		sa = a;
		sb = b;
	}
	switch (c) {
	case Cieq: return a == b;
	case Cine: return a != b;
	case Cisge: return sa >= sb;
	case Cisgt: return sa > sb;
	case Cisle: return sa <= sb;
	case Cislt: return sa < sb;
	case Ciuge: return a >= b;
	case Ciugt: return a > b;
	case Ciule: return a <= b;
	case Ciult: return a < b;
	}
	return -1;
}

static int
fcmp(int c, double a, double b)
{
	switch (c) {
	case Cfeq: return a == b;
	case Cfge: return a >= b;
	case Cfgt: return a > b;
	case Cfle: return a <= b;
	case Cflt: return a < b;
	case Cfne: return a != b;
	case Cfo: return a == a && b == b;
	case Cfuo: return a != a || b != b;
	}
	return -1;
}

static int
popc(uint64_t x)
{
	int n;

	for (n = 0; x; x &= x-1)
		n++;
	return n;
}

/* an aggregate parameter is the function's own copy of the argument at
 * a: a slot of its frame. What the caller or an opaque call does to the
 * argument later does not reach it (the inliner copies too, inline.c) */
static uint64_t
parcopy(St *s, uint64_t a, uint64_t n)
{
	uint64_t p, k;
	int px;

	p = (s->stk + 15) & -16ull;
	if (n > (1u << 20) || p + n + 1 - STK0 >= STKN || s->nalloc == NSlot) {
		tv_bail(s, "stack");
		return 0;
	}
	s->stk = p + (n ? n : 1);
	s->abase[s->nalloc] = p;
	s->asize[s->nalloc++] = n;
	for (k = 0; k < n && !s->bail; k++) {
		px = 0;
		uint64_t v = tv_mload(s, a+k, 1, &px);
		if (!px)  /* an undefined byte stays so */
			tv_mstore(s, p+k, v, 1);
	}
	return p;
}

/* one instruction; 0 to go on, 1 when the run stops */
static int
step(St *s, Ins *i)
{
	uint64_t a, b, x, sz, esc[NArg];
	uint nesc;
	int pa, pb, px, w, op, k, n;
	double da, db;

	pa = pb = 0;
	op = i->op;
	w = KWIDE(i->cls);
	px = 0;
	x = 0;
	switch (op) {
	case Onop: case Odbgloc:
		return 0;
	case Opar: case Oparsb: case Oparub: case Oparsh: case Oparuh:
	case Oparc: case Opare:
		if (s->npar >= NArg) {
			tv_bail(s, "params");
			return 1;
		}
		x = s->in[s->npar++];
		switch (op) {
		case Oparsb: x = (int8_t)x; break;
		case Oparub: x = (uint8_t)x; break;
		case Oparsh: x = (int16_t)x; break;
		case Oparuh: x = (uint16_t)x; break;
		case Oparc:
			if (!s->depth)  /* any contents */
				x = tv_sp.parc + (x & 0xfff) * 0x10000;
			if (rtype(i->arg[0]) == RType)
				x = parcopy(s, x, typ[i->arg[0].val].size);
			break;
		}
		goto def;
	case Oarg: case Oargsb: case Oargub: case Oargsh: case Oarguh:
	case Oargc: case Oarge: case Osysarg:
		if (s->narg >= NArg) {
			tv_bail(s, "args");
			return 1;
		}
		a = tv_ref(s, i->arg[op == Oargc], &pa);
		switch (op) {
		case Oargsb: a = (int8_t)a; break;
		case Oargub: a = (uint8_t)a; break;
		case Oargsh: a = (int16_t)a; break;
		case Oarguh: a = (uint16_t)a; break;
		default: a = tv_norm(i->cls, a);
		}
		switch (op) {
		case Oargsb: case Oargub: pa &= 1; break;
		case Oargsh: case Oarguh: pa &= 3; break;
		default: pa = pnorm(i->cls, pa);
		}
		s->argsz[s->narg] = 0;
		if (op == Oargc && rtype(i->arg[0]) == RType)
			s->argsz[s->narg] = typ[i->arg[0].val].size;
		s->argv[s->narg] = a;
		s->argp[s->narg++] = pa;
		return 0;
	case Oargv:
		s->argsz[s->narg] = 0;
		s->argv[s->narg] = 0xa9;
		s->argp[s->narg++] = 0;
		return 0;
	case Ocall: case Osyscall:
		if (op == Ocall && tv_callee) {
			Fn *cf = tv_callee(s->fn, i->arg[0]);
			uint64_t cin[NArg];
			if (cf) {
				for (k = 0; k < (int)s->narg; k++) {
					cin[k] = s->argv[k];
					px |= s->argp[k];
				}
				s->narg = 0;
				if (px) {
					fault(s, "undefined call argument");
					return 1;
				}
				if (s->depth >= 8) {
					tv_bail(s, "depth");
					return 1;
				}
				if (frame(s, cf, cin, &x))
					return 1;
				px = 0;
				x = tv_norm(i->cls, x);
				if (!req(i->to, R))
					goto def;
				return 0;
			}
		}
		a = tv_ref(s, i->arg[0], &pa);
		x = tv_mix(a, op);
		nesc = 0;  /* the stack pointers the callee gets */
		for (k = 0; k < (int)s->narg; k++) {
			px |= s->argp[k];
			if (s->argsz[k]) {
				/* by value: the callee sees a copy, so what
				 * it holds counts, not where */
				x = tv_mix(x, tv_aggh(s, s->argv[k], s->argsz[k], esc, &nesc));
				continue;
			}
			if (tv_isstk(s->argv[k]) && nesc < NArg)
				esc[nesc++] = s->argv[k];
			x = tv_mix(x, evval(s->argv[k]));
		}
		if (pa || px) {
			fault(s, "undefined call argument");
			return 1;
		}
		if (tv_debug > 1) {
			fprintf(stderr, "tv:   call %llx args", (unsigned long long)a);
			for (k = 0; k < (int)s->narg; k++)
				fprintf(stderr, " %llx%s", (unsigned long long)evval(s->argv[k]),
					s->argsz[k] ? "(agg)" : "");
			fprintf(stderr, " mem %llx\n", (unsigned long long)memhash(s));
		}
		x = tv_mix(x, memhash(s));
		x = tv_mix(x, tv_callreads(s, esc, nesc));
		event(s, "call", x);
		tv_callwrites(s, x, esc, nesc);
		s->narg = 0;
		s->epoch++;
		x = s->zcalls ? 0 : tv_mix(x, s->o->nev);
		if (!req(i->arg[1], R))  /* aggregate result: a pointer to it */
			x = tv_sp.agg + (x & 0xfff) * 0x10000;
		x = tv_norm(i->cls, x);
		if (!req(i->to, R))
			goto def;
		return 0;
	case Oalloc4: case Oalloc8: case Oalloc16:
		sz = tv_ref(s, i->arg[0], &pa);
		if (pa || sz > (1u << 20)) {
			tv_bail(s, "alloc size");
			return 1;
		}
		n = op == Oalloc4 ? 4 : op == Oalloc8 ? 8 : 16;
		s->stk = (s->stk + n - 1) & -(uint64_t)n;
		x = s->stk;
		s->stk += sz ? sz : 1;
		if (s->nalloc == NSlot) {
			tv_bail(s, "slots");
			return 1;
		}
		s->abase[s->nalloc] = x;
		s->asize[s->nalloc++] = sz;
		if (s->stk - STK0 >= STKN) {
			tv_bail(s, "stack");
			return 1;
		}
		goto def;
	case Oblit0:
		return 0;  /* run with its blit1 */
	case Oblit1:
		a = tv_ref(s, (i-1)->arg[0], &pa);
		b = tv_ref(s, (i-1)->arg[1], &pb);
		sz = abs(rsval(i->arg[0]));
		if (pa || pb) {
			fault(s, "undefined address");
			return 1;
		}
		/* a negative size copies from the last byte down (coalesce
		 * puts overlapping slots in the same place) */
		for (n = 0; n < (int)sz; n++) {
			k = rsval(i->arg[0]) < 0 ? (int)sz-1-n : n;
			px = 0;
			x = tv_mload(s, a+k, 1, &px);
			if (px)
				tv_mundef(s, b+k);
			else
				tv_mstore(s, b+k, x, 1);
		}
		return 0;
	case Osel0:
		s->sel = tv_ref(s, i->arg[0], &pa) != 0;
		s->selp = pa;
		return 0;
	case Osel1:
		a = tv_ref(s, i->arg[0], &pa);
		b = tv_ref(s, i->arg[1], &pb);
		if (s->selp) {
			px = 0xff;
			x = 0;
		} else {
			x = s->sel ? a : b;
			px = s->sel ? pa : pb;
		}
		goto def;
	}
	if (isstore(op) || isvstore(op)) {
		n = isstore(op) ? op - Ostoreb : op - Ovstoreb;
		a = tv_ref(s, i->arg[0], &pa);
		b = tv_ref(s, i->arg[1], &pb);
		if (pb) {
			fault(s, "store to an undefined address");
			return 1;
		}
		sz = (uint64_t[]){1, 2, 4, 8, 4, 8}[n];
		if (pa &= (1 << sz) - 1) {
			/* undefined contents: forget those bytes */
			for (k = 0; k < (int)sz; k++)
				if (pa >> k & 1)
					tv_mundef(s, b+k);
				else
					tv_mstore(s, b+k, a >> 8*k, 1);
			if (isvstore(op)) {
				fault(s, "undefined volatile store");
				return 1;
			}
			return 0;
		}
		tv_mstore(s, b, a, sz);
		if (isvstore(op))
			event(s, "vstore", tv_mix(a, b));
		return 0;
	}
	if (isload(op) || isvload(op)) {
		n = isload(op) ? op - Oloadsb : op - Ovloadsb;
		a = tv_ref(s, i->arg[0], &pa);
		if (pa) {
			fault(s, "load from an undefined address");
			return 1;
		}
		switch (n) {
		case 0: x = (int8_t)tv_mload(s, a, 1, &px); break;
		case 1: x = (uint8_t)tv_mload(s, a, 1, &px); break;
		case 2: x = (int16_t)tv_mload(s, a, 2, &px); break;
		case 3: x = (uint16_t)tv_mload(s, a, 2, &px); break;
		case 4: x = (int32_t)tv_mload(s, a, 4, &px); break;
		case 5: x = (uint32_t)tv_mload(s, a, 4, &px); break;
		default: x = tv_mload(s, a, KWIDE(i->cls) ? 8 : 4, &px);
		}
		if (px && n < 6 && !(n & 1))
			px = 0xff;  /* the sign */
		if (isvload(op))
			event(s, "vload", tv_mix(a, x));
		goto def;
	}
	if (isqop(op))
		return tv_qop(s, i);
	if (op == Ocopy && (k = tv_qcopy(s, i->to, i->arg[0])))
		return k == 1;
	if (op == Oprefetch)
		return 0;
	if (op >= Onop) {
		if (getenv("SIGIL_TV_DEBUG"))
			fprintf(stderr, "tv: op %s\n", optab[op].name);
		tv_bail(s, "op");
		return 1;
	}
	a = tv_ref(s, i->arg[0], &pa);
	b = tv_ref(s, i->arg[1], &pb);
	if (Ocmpw <= op && op <= Ocmpw1) {
		pa &= 0xf;
		pb &= 0xf;
	}
	px = pa | pb ? 0xff : 0;
	if (Ocmpw <= op && op <= Ocmpl1) {
		k = op <= Ocmpw1 ? op - Ocmpw : op - Ocmpl;
		x = icmp(k, op > Ocmpw1, a, b);
		goto def;
	}
	if (Ocmps <= op && op <= Ocmps1) {
		x = fcmp(op - Ocmps, ass(a), ass(b));
		goto def;
	}
	if (Ocmpd <= op && op <= Ocmpd1) {
		x = fcmp(op - Ocmpd, asd(a), asd(b));
		goto def;
	}
	if (KBASE(i->cls) == 1 && op != Ocast && op != Ocopy && op != Oswtof
	&& op != Ouwtof && op != Osltof && op != Oultof && op != Oexts
	&& op != Otruncd) {
		if (i->cls == Kd) {
			da = asd(a);
			db = asd(b);
		} else {
			da = ass(a);
			db = ass(b);
		}
		switch (op) {
		case Oadd: da = da + db; break;
		case Osub: da = da - db; break;
		case Oneg: da = -da; break;
		case Omul: da = da * db; break;
		case Odiv: da = da / db; break;
		default:
			if (getenv("SIGIL_TV_DEBUG"))
			fprintf(stderr, "tv: op %s\n", optab[op].name);
		tv_bail(s, "op");
			return 1;
		}
		x = i->cls == Kd ? ofd(da) : ofs((float)da);
		goto def;
	}
	/* a w op reads 32 bits; conversions read their operand's own class */
	if (!w && op != Otruncd && op != Osltof && op != Oultof
	&& op != Odtosi && op != Odtoui && op != Ostosi && op != Ostoui) {
		a = (uint32_t)a;
		b = (uint32_t)b;
	}
	px = pop(op, w || op == Oextuw || op == Oextsw || op == Otruncd
		|| op == Osltof || op == Oultof || op == Odtosi || op == Odtoui,
		a, b, pa, pb);
	switch (op) {
	case Ocopy: case Oprov: x = a; break;
	case Ocast: x = a; break;
	case Oadd: x = a + b; break;
	case Osub: x = a - b; break;
	case Oneg: x = -a; break;
	case Omul: x = a * b; break;
	case Oand: x = a & b; break;
	case Oor: x = a | b; break;
	case Oxor: x = a ^ b; break;
	case Oshl: x = a << (b & (w ? 63 : 31)); break;
	case Oshr: x = a >> (b & (w ? 63 : 31)); break;
	case Oror: {
		uint64_t sh = b & (w ? 63 : 31);
		x = sh ? ((a >> sh) | (a << ((w ? 64 : 32) - sh))) : a;
		break;
	}
	case Osar:
		x = w ? (uint64_t)((int64_t)a >> (b & 63))
			: (uint64_t)((int32_t)a >> (b & 31));
		break;
	case Odiv: case Orem: case Oudiv: case Ourem:
		if (px)
			break;
		if (b == 0
		|| ((op == Odiv || op == Orem)
		&& (w ? a == (uint64_t)INT64_MIN && b == (uint64_t)-1
			: a == (uint32_t)INT32_MIN && b == (uint32_t)-1))) {
			event(s, "trap", 0);
			s->o->trap = 1;
			return 1;
		}
		if (w)
			x = op == Odiv ? (uint64_t)((int64_t)a / (int64_t)b)
			: op == Orem ? (uint64_t)((int64_t)a % (int64_t)b)
			: op == Oudiv ? a / b : a % b;
		else
			x = op == Odiv ? (uint64_t)((int32_t)a / (int32_t)b)
			: op == Orem ? (uint64_t)((int32_t)a % (int32_t)b)
			: op == Oudiv ? a / b : a % b;
		break;
	case Oumulh:
		x = w ? (uint64_t)(((unsigned __int128)a * b) >> 64)
			: (a * b) >> 32;
		break;
	case Osmulh:
		x = w ? (uint64_t)(((__int128)(int64_t)a * (int64_t)b) >> 64)
			: (uint64_t)(((int64_t)(int32_t)a * (int32_t)b) >> 32);
		break;
	case Oclz:
		x = w ? (a ? __builtin_clzll(a) : 64) : (a ? __builtin_clz(a) : 32);
		break;
	case Octz:
		x = w ? (a ? __builtin_ctzll(a) : 64) : (a ? __builtin_ctz(a) : 32);
		break;
	case Opopcnt: x = popc(a); break;
	case Oaddsl1: case Oaddsl2: case Oaddsl3: case Oaddsl4:
		x = a + (b << (op - Oaddsl1 + 1));
		break;
	case Oandn: x = a & ~b; break;
	case Oextsb: x = (int8_t)a; break;
	case Oextub: x = (uint8_t)a; break;
	case Oextsh: x = (int16_t)a; break;
	case Oextuh: x = (uint16_t)a; break;
	case Oextsw: x = (int32_t)a; break;
	case Oextuw: x = (uint32_t)a; break;
	case Oexts: x = ofd(ass(a)); break;
	case Otruncd: x = ofs((float)asd(a)); break;
	case Oswtof: case Ouwtof: case Osltof: case Oultof:
		da = op == Oswtof ? (double)(int32_t)a
			: op == Ouwtof ? (double)(uint32_t)a
			: op == Osltof ? (double)(int64_t)a : (double)a;
		if (i->cls == Ks)  /* round once, from the integer */
			x = ofs(op == Oswtof ? (float)(int32_t)a
				: op == Ouwtof ? (float)(uint32_t)a
				: op == Osltof ? (float)(int64_t)a : (float)a);
		else
			x = ofd(da);
		break;
	case Ostosi: case Ostoui: case Odtosi: case Odtoui:
		da = op == Ostosi || op == Ostoui ? ass(a) : asd(a);
		/* out of range is undefined in C and in sigil */
		if (da != da || da <= -9.3e18 || da >= 1.8e19
		|| ((op == Ostosi || op == Odtosi) && da >= 9.2e18)
		|| ((op == Ostoui || op == Odtoui) && da < 0)) {
			px = 1;
			x = 0;
			break;
		}
		if (op == Ostosi || op == Odtosi)
			x = w ? (uint64_t)(int64_t)da : (uint64_t)(int32_t)da;
		else
			x = w ? (uint64_t)da : (uint64_t)(uint32_t)da;
		break;
	default:
		if (getenv("SIGIL_TV_DEBUG"))
			fprintf(stderr, "tv: op %s\n", optab[op].name);
		tv_bail(s, "op");
		return 1;
	}
def:
	if (rtype(i->to) != RTmp || i->to.val < Tmp0) {
		tv_bail(s, "result");
		return 1;
	}
	s->val[i->to.val] = tv_norm(i->cls, x);
	s->poi[i->to.val] = pnorm(i->cls, px);
	s->isv[i->to.val] = 0;
	return 0;
}

/* runs fn in s from its entry, with inputs in: 0 when it returns (*rv,
 * from a callee), 1 when the run stops (the function returned, a trap,
 * hlt, or no verdict) */
static int
frame(St *s, Fn *fn, uint64_t *in, uint64_t *rv)
{
	Fn *sfn;
	uint64_t *sval, *sin;
	uchar *spoi, *sisv;
	uchar (*svec)[16];
	uchar pvec[256][16], pisv[256];
	uint snpar;
	int ssel, sselp, r;
	Blk *b, *prev, *nx;
	Phi *p;
	Ins *i;
	uint k, nphi;
	uint64_t x, pv[256];
	uchar pp[256];
	int px, top;

	top = s->fn == 0;
	sfn = s->fn; sval = s->val; spoi = s->poi; sin = s->in;
	svec = s->vec; sisv = s->isv;
	snpar = s->npar; ssel = s->sel; sselp = s->selp;
	if (!top)
		s->depth++;
	s->fn = fn;
	s->in = in;
	s->npar = 0;
	s->val = emalloc(fn->ntmp * sizeof s->val[0]);
	s->poi = emalloc(fn->ntmp);
	s->vec = emalloc(fn->ntmp * sizeof s->vec[0]);
	s->isv = emalloc(fn->ntmp);
	r = 1;
	*rv = 0;
	prev = 0;
	for (b = fn->start; b && !s->bail;) {
		if (++s->steps > s->maxstep) {  /* blocks count too: empty loops */
			if (getenv("SIGIL_TV_DEBUG"))
				fprintf(stderr, "tv: steps in %s @%s\n", fn->name, b->name);
			tv_bail(s, "steps");
			goto out;
		}
		/* phis, all at once */
		nphi = 0;
		for (p = b->phi; p; p = p->link, nphi++) {
			if (nphi == 256) {
				tv_bail(s, "phis");
				goto out;
			}
			for (k = 0; k < p->narg; k++)
				if (p->blk[k] == prev)
					break;
			if (k == p->narg) {
				fault(s, "phi without the edge");
				goto out;
			}
			px = 0;
			pisv[nphi] = rtype(p->arg[k]) == RTmp && p->arg[k].val >= Tmp0
				&& s->isv[p->arg[k].val];
			if (pisv[nphi])
				memcpy(pvec[nphi], s->vec[p->arg[k].val], 16);
			pv[nphi] = tv_norm(p->cls, tv_ref(s, p->arg[k], &px));
			pp[nphi] = pnorm(p->cls, px);
		}
		for (nphi = 0, p = b->phi; p; p = p->link, nphi++) {
			s->val[p->to.val] = pv[nphi];
			s->poi[p->to.val] = pp[nphi];
			s->isv[p->to.val] = pisv[nphi];
			if (pisv[nphi])
				memcpy(s->vec[p->to.val], pvec[nphi], 16);
		}
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			if (++s->steps > s->maxstep) {
				tv_bail(s, "steps");
				goto out;
			}
			if (step(s, i) || s->bail)
				goto out;
		}
		px = 0;
		nx = 0;
		switch (b->jmp.type) {
		case Jret0:
			if (top)
				event(s, "ret", memhash(s));
			else
				r = 0;
			goto out;
		case Jretw: case Jretl: case Jrets: case Jretd:
		case Jretsb: case Jretub: case Jretsh: case Jretuh: case Jretc:
			x = tv_ref(s, b->jmp.arg, &px);
			switch (b->jmp.type) {
			case Jretw: case Jrets: x = (uint32_t)x; px &= 0xf; break;
			case Jretsb: x = (int8_t)x; px &= 1; break;
			case Jretub: x = (uint8_t)x; px &= 1; break;
			case Jretsh: x = (int16_t)x; px &= 3; break;
			case Jretuh: x = (uint16_t)x; px &= 3; break;
			}
			if (px) {
				fault(s, "undefined result");
				goto out;
			}
			if (!top) {
				*rv = x;
				r = 0;
				goto out;
			}
			if (b->jmp.type == Jretc && fn->retty >= 0) {
				/* an aggregate: what it holds, not where */
				uint64_t h = 0, n = typ[fn->retty].size, v;
				int pb;
				for (k = 0; k < n && k < 4096; k++) {
					pb = 0;
					v = tv_mload(s, x+k, 1, &pb);
					/* undefined in the original: anything goes */
					if (!s->orig0)
						s->o->retpoi[k] = pb;
					if (!s->orig0 ? pb : s->orig0->retpoi[k])
						continue;
					h = tv_mix(h, pb ? 0x1ff : v);
				}
				x = h;
			}
			if (tv_debug > 1)
				fprintf(stderr, "tv:   ret value %llx\n", (unsigned long long)x);
			event(s, "ret", tv_mix(evval(x), memhash(s)));
			goto out;
		case Jhlt:
			event(s, "hlt", 0);
			goto out;
		case Jjmp:
			nx = b->s1;
			break;
		case Jjnz:
			x = tv_ref(s, b->jmp.arg, &px);
			if (px & 0xf) {
				fault(s, "branch on an undefined value");
				goto out;
			}
			nx = (uint32_t)x ? b->s1 : b->s2;
			break;
		case Jswitch:
			x = tv_ref(s, b->jmp.arg, &px);
			if (px) {
				fault(s, "switch on an undefined value");
				goto out;
			}
			nx = x < b->nsw ? b->sw[x] : b->s1;
			break;
		default:
			tv_bail(s, "jump");
			goto out;
		}
		prev = b;
		b = nx;
	}
	if (!b)
		fault(s, "fell off");
out:
	free(s->val);
	free(s->poi);
	free(s->vec);
	free(s->isv);
	s->fn = sfn; s->val = sval; s->poi = spoi; s->in = sin;
	s->vec = svec; s->isv = sisv;
	s->npar = snpar; s->sel = ssel; s->selp = sselp;
	if (!top)
		s->depth--;
	return r || s->bail;
}

/* orig0: the original's run on the same inputs, 0 when this is it */
void
tv_run(Fn *fn, uint64_t *in, Out *o, Out *orig0, uint maxstep, int zcalls, uint shift)
{
	St s;
	uint64_t rv;

	memset(o, 0, offsetof(Out, callpoi));
	if (!orig0)
		memset(o->callpoi, 0, sizeof o->callpoi);
	memset(&s, 0, sizeof s);
	s.o = o;
	s.orig0 = orig0;
	/* one map for every run, cleared by its used list */
	static MEnt *mem;
	static uint *used;
	if (!mem) {
		mem = emalloc(NMem * sizeof mem[0]);
		used = emalloc(NMem/2 * sizeof used[0]);
	}
	s.mem = mem;
	s.used = used;
	static uint64_t *abase, *asize;
	if (!abase) {
		abase = emalloc(NSlot * sizeof abase[0]);
		asize = emalloc(NSlot * sizeof asize[0]);
	}
	s.abase = abase;
	s.asize = asize;
	tv_space();
	s.stk = STK0 + shift;  /* where the first slot goes */
	s.maxstep = maxstep;
	s.zcalls = zcalls;
	s.epoch = 1;
	s.seed = tv_mix(in[0], tv_mix(in[1], in[2]));
	if (tv_debug < 0)
		tv_debug = getenv("SIGIL_TV_DEBUG") ? atoi(getenv("SIGIL_TV_DEBUG")) : 0;
	frame(&s, fn, in, &rv);
	o->steps = s.steps;
	for (uint k = 0; k < s.nmem; k++)
		mem[used[k]].used = 0;
}

static uint64_t tbl[] = {
	0, 1, -1ull, 2, 3, 7, 8, 0x7f, 0x80, 0xff, 100, 1000,
	0x7fffffff, 0x80000000, 0xffffffff, 0x7fffffffffffffffull,
	0x8000000000000000ull, 16, 31, 63, 64, 5, -2ull, -8ull,
};

void
tv_inputs(Fn *fn, int r, uint64_t *in)
{
	Ins *i;
	uint n, k;
	uint64_t x;
	int cls;

	for (k = 0; k < NArg; k++)
		in[k] = 0;
	n = 0;
	for (i = fn->start->ins; i < &fn->start->ins[fn->start->nins]; i++) {
		if (!ispar(i->op) || n >= NArg)
			continue;
		if (r < 10)
			x = tbl[(r * 7 + n * 3 + (r > 4 ? n : 0)) % (sizeof tbl / sizeof tbl[0])];
		else
			x = tv_mix(r * 977 + n, 0x51e);
		if (r >= 13 && (x >> 8))  /* small: counts and indexes */
			x &= 0x3f;
		cls = i->cls;
		if (cls == Kd)
			x = ofd(r < 10 ? (double)(int64_t)x / 4 : (double)(x & 0xffff) / 16 - 1000);
		else if (cls == Ks)
			x = ofs(r < 10 ? (float)(int64_t)x / 4 : (float)(x & 0xffff) / 16 - 1000);
		in[n++] = x;
	}
}
