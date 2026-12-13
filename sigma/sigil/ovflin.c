#include "all.h"

/* ovflin.c: the arm backends' overflow-test fusion (arm64/isel.c,
 * arm32/isel.c ovfjmp) after gvn's assoccon. assoccon turns
 * r = (x+c1)+c2 into x+(c1+c2) while the overflow test still reads
 * p = x+c1, so the test no longer has the add's own shape. These record
 * x + c for each temp defined as add/sub of a temp and a constant, so
 * ovfjmp can check r == p + q and still test p + q with flags. */

typedef struct { Ref x; int64_t c; } Lin;
static Lin *lin;
static uint nlin;

void
ovflin_fill(Fn *fn)
{
	Blk *b;
	Ins *i;
	Con *c;

	ovflin_free();
	nlin = fn->ntmp;
	lin = emalloc(nlin * sizeof lin[0]);
	for (b=fn->start; b; b=b->link)
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if ((i->op != Oadd && i->op != Osub) || KBASE(i->cls) != 0
			|| rtype(i->to) != RTmp || i->to.val >= nlin
			|| rtype(i->arg[0]) != RTmp || rtype(i->arg[1]) != RCon)
				continue;
			c = &fn->con[i->arg[1].val];
			if (c->type != CBits)
				continue;
			lin[i->to.val].x = i->arg[0];
			lin[i->to.val].c = i->op == Oadd ? c->bits.i
				: (int64_t)(0 - (uint64_t)c->bits.i);
		}
}

void
ovflin_free(void)
{
	free(lin);
	lin = 0;
	nlin = 0;
}

static Lin
linof(Ref r)
{
	if (rtype(r) == RTmp && r.val < nlin && !req(lin[r.val].x, R))
		return lin[r.val];
	return (Lin){r, 0};
}

/* res == p + q (sub: p - q) in class k, q a constant */
int
ovflin_sum(Fn *fn, Ref res, Ref p, Ref q, int sub, int k)
{
	Lin a, b;
	uint64_t d, m;

	if (!lin || rtype(p) != RTmp || rtype(q) != RCon
	|| fn->con[q.val].type != CBits)
		return 0;
	a = linof(res);
	b = linof(p);
	if (!req(a.x, b.x))
		return 0;
	d = (uint64_t)fn->con[q.val].bits.i;
	if (sub)
		d = 0 - d;
	m = k == Kw ? 0xffffffffull : ~0ull;
	return (((uint64_t)b.c + d) & m) == ((uint64_t)a.c & m);
}

/* r = x + C and a = x + c1 (a a temp of its own): 1 and *q = C - c1 */
int
ovflin_diff(Ref r, Ref a, int k, int64_t *q)
{
	Lin lr, la;

	if (!lin || rtype(a) != RTmp)
		return 0;
	lr = linof(r);
	la = linof(a);
	if (req(la.x, a) || !req(lr.x, la.x))
		return 0;
	*q = (int64_t)((uint64_t)lr.c - (uint64_t)la.c);
	if (k == Kw)
		*q = (int32_t)*q;
	return 1;
}
