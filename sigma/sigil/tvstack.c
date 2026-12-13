#include "all.h"
#include "tv.h"

/* The stack as opaque calls see it, for the evaluator of SIGIL_VALIDATE
 * (tveval.c): a call given a stack pointer (as an argument, or inside an
 * aggregate passed by value) may read the slot it points into and write
 * it. Where a slot is is the pass's choice (coalesce shares them), so a
 * stack pointer counts as one value; what the slot holds counts. */

/* a hash of the n bytes at p (undefined ones count as one value); an
 * aligned word that is a stack pointer counts as one, as in events, and
 * goes in esc (the callee can write through it) */
uint64_t
tv_aggh(St *s, uint64_t p, uint n, uint64_t *esc, uint *nesc)
{
	uint64_t h, v;
	uint k;
	int pb;

	h = n;
	for (k = 0; k < n && k < 4096;) {
		pb = 0;
		if (k + tv_sp.ptr <= n && !((p + k) & (tv_sp.ptr - 1))) {
			v = tv_mload(s, p+k, tv_sp.ptr, &pb);
			if (!pb && tv_isstk(v)) {
				if (*nesc < NArg)
					esc[(*nesc)++] = v;
				h = tv_mix(h, STK0);
				k += tv_sp.ptr;
				continue;
			}
			pb = 0;
		}
		v = tv_mload(s, p+k, 1, &pb);
		h = tv_mix(h, pb ? 0x1ff : v);
		k++;
	}
	return h;
}

/* an opaque call given a pointer into a stack slot may write the slot
 * from there on: it does, bytes that are a hash of the call (which both
 * versions make alike: stack pointers are one value in events) and of
 * the offset. A pointer outside every slot makes the stack unknown. */
/* the slot p points into (slots are made at rising addresses), or -1 */
static uint
slotof(St *s, uint64_t p)
{
	uint lo, hi, m;

	lo = 0;
	hi = s->nalloc;
	while (lo < hi) {
		m = (lo + hi) / 2;
		if (s->abase[m] <= p)
			lo = m + 1;
		else
			hi = m;
	}
	if (lo == 0 || p - s->abase[lo-1] >= s->asize[lo-1])
		return -1u;
	return lo - 1;
}

/* key in the set (add: put it there); 0 when it is not (or it is full) */
static int
poiset(uint64_t *set, uint64_t key, int add)
{
	uint h, n;

	for (h = (uint)key & 4095, n = 0; n < 4096; h = (h+1) & 4095, n++) {
		if (set[h] == key)
			return 1;
		if (!set[h]) {
			if (add)
				set[h] = key;
			return add;
		}
	}
	return 0;
}

/* what an opaque call can read through the stack pointers it gets: the
 * bytes of each slot from the pointer on, but those the original had not
 * defined (a pass may give them a value) */
uint64_t
tv_callreads(St *s, uint64_t *esc, uint nesc)
{
	uint64_t h, p, e, v;
	uint64_t key;
	uint k, a;
	int pb;

	h = 0;
	for (k = 0; k < nesc; k++) {
		p = esc[k];
		a = slotof(s, p);
		if (a == -1u)
			continue;
		e = s->abase[a] + s->asize[a];
		for (; p < e && p - esc[k] < 4096; p++) {
			pb = 0;
			/* a stack pointer held there: one value, as in events */
			if (!(p & (tv_sp.ptr - 1)) && p + tv_sp.ptr <= e) {
				v = tv_mload(s, p, tv_sp.ptr, &pb);
				if (!pb && tv_isstk(v)) {
					h += tv_mix(tv_mix(k, p - esc[k]), STK0);
					p += tv_sp.ptr - 1;
					continue;
				}
				pb = 0;
			}
			v = tv_mload(s, p, 1, &pb);
			key = tv_mix(tv_mix(s->o->nev, k), p - esc[k]) | 1;
			if (!s->orig0) {  /* the original: note what it lacks */
				if (!pb)
					h += tv_mix(tv_mix(k, p - esc[k]), v);
				else if (!poiset(s->o->callpoi, key, 1))
					tv_bail(s, "memory");
			} else if (!poiset(s->orig0->callpoi, key, 0))
				h += tv_mix(tv_mix(k, p - esc[k]), pb ? 0x1ff : v);
			if (tv_debug > 2)
				fprintf(stderr, "tv:     %s arg %u +%llu %s%02llx\n",
					s->orig0 ? "after " : "before", k,
					(unsigned long long)(p - esc[k]), pb ? "undef " : "",
					(unsigned long long)v);
		}
	}
	return h;
}

void
tv_callwrites(St *s, uint64_t h, uint64_t *esc, uint nesc)
{
	uint64_t p, e;
	uint k, a;

	for (k = 0; k < nesc; k++) {
		p = esc[k];
		a = slotof(s, p);
		if (a == -1u) {
			s->sesc++;
			continue;
		}
		e = s->abase[a] + s->asize[a];
		for (; p < e && !s->bail; p++)
			tv_mstore(s, p, tv_mix(h, (p - esc[k]) * 31 + k), 1);
	}
}
