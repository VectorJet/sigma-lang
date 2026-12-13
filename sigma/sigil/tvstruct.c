#include "all.h"
#include "tv.h"

/* A structural check for remat (SIGIL_VALIDATE), which runs after
 * instruction selection, where the evaluator cannot follow: remat only
 * makes constants again where they are used. Both versions are read with
 * every temp that holds a constant (one copy of it, or a copy of such a
 * temp) standing for that constant, as the value it has at the class it
 * is read at; those copies themselves are left out. The rest must be the
 * same instructions in the same order. */

typedef struct KV KV;
struct KV {
	int has;
	uint64_t v;   /* the bits, cut to the temp's class */
	int addr;     /* a symbol's address */
	Sym sym;
	int op;       /* Ocopy or Oaddr */
};

static uint64_t
cut(int cls, uint64_t x)
{
	return KWIDE(cls) ? x : (uint32_t)x;
}

/* the constant each temp holds */
static KV *
consts(Fn *fn)
{
	KV *kv;
	int *ndef;
	Blk *b;
	Ins *i;
	Phi *p;
	Con *c;
	int t, ch;
	Ref r;

	kv = emalloc(fn->ntmp * sizeof kv[0]);
	ndef = emalloc(fn->ntmp * sizeof ndef[0]);
	for (b = fn->start; b; b = b->link) {
		for (p = b->phi; p; p = p->link)
			if (rtype(p->to) == RTmp)
				ndef[p->to.val] += 2;
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp)
				ndef[i->to.val]++;
	}
	do {
		ch = 0;
		for (b = fn->start; b; b = b->link)
			for (i = b->ins; i < &b->ins[b->nins]; i++) {
				if (rtype(i->to) != RTmp || i->to.val < Tmp0)
					continue;
				t = i->to.val;
				if (ndef[t] != 1 || kv[t].has)
					continue;
				if (i->op != Ocopy && i->op != Oaddr)
					continue;
				r = i->arg[0];
				if (rtype(r) == RCon) {
					c = &fn->con[r.val];
					if (c->type == CUndef)
						continue;
					kv[t].has = 1;
					kv[t].op = i->op;
					kv[t].addr = c->type == CAddr;
					kv[t].sym = c->sym;
					kv[t].v = cut(i->cls, c->bits.i);
					ch = 1;
				} else if (rtype(r) == RTmp && r.val >= Tmp0 && kv[r.val].has
				&& KBASE(fn->tmp[r.val].cls) == KBASE(i->cls)) {
					/* a copy at l of a w temp holds the w bits */
					kv[t] = kv[r.val];
					kv[t].op = i->op;
					kv[t].v = cut(i->cls, kv[r.val].v);
					ch = 1;
				}
			}
	} while (ch);
	free(ndef);
	return kv;
}

static int
sameref(Fn *fa, KV *ka, Ref a, Fn *fb, KV *kb, Ref b)
{
	KV *x, *y;
	Con *ca, *cb;
	KV cx, cy;

	if (rtype(a) == RMem && rtype(b) == RMem) {
		Mem *ma = &fa->mem[a.val], *mb = &fb->mem[b.val];
		return ma->scale == mb->scale
			&& ma->offset.type == mb->offset.type
			&& ma->offset.bits.i == mb->offset.bits.i
			&& sameref(fa, ka, ma->base, fb, kb, mb->base)
			&& sameref(fa, ka, ma->index, fb, kb, mb->index);
	}
	x = rtype(a) == RTmp && a.val >= Tmp0 && ka[a.val].has ? &ka[a.val] : 0;
	y = rtype(b) == RTmp && b.val >= Tmp0 && kb[b.val].has ? &kb[b.val] : 0;
	if (!x && rtype(a) == RCon && rtype(b) == RCon) {
		ca = &fa->con[a.val];
		cb = &fb->con[b.val];
		return ca->type == cb->type && ca->bits.i == cb->bits.i
			&& (ca->type != CAddr || (ca->sym.id == cb->sym.id
				&& ca->sym.type == cb->sym.type));
	}
	if (!x && !y)
		return req(a, b);
	/* a constant temp against the constant written in */
	if (!x && rtype(a) == RCon) {
		ca = &fa->con[a.val];
		cx = (KV){1, ca->bits.i, ca->type == CAddr, ca->sym, 0};
		x = &cx;
	}
	if (!y && rtype(b) == RCon) {
		cb = &fb->con[b.val];
		cy = (KV){1, cb->bits.i, cb->type == CAddr, cb->sym, 0};
		y = &cy;
	}
	if (!x || !y)
		return 0;
	return x->v == y->v && x->addr == y->addr
		&& (!x->addr || (x->sym.id == y->sym.id && x->sym.type == y->sym.type));
}

/* the next instruction that is not a constant's copy (or a nop) */
static Ins *
next(Ins *i, Ins *e, KV *kv)
{
	for (; i < e; i++) {
		if (i->op == Onop)
			continue;
		if ((i->op == Ocopy || i->op == Oaddr) && rtype(i->to) == RTmp
		&& i->to.val >= Tmp0 && kv[i->to.val].has)
			continue;
		return i;
	}
	return 0;
}

/* 0 when the two agree; else why not */
char *
tv_struct(Fn *a, Fn *b)
{
	KV *ka, *kb;
	Blk *x, *y;
	Ins *i, *j, *ie, *je;
	Phi *p, *q;
	uint k;
	char *why;

	ka = consts(a);
	kb = consts(b);
	why = 0;
	for (x = a->start, y = b->start; x && y && !why; x = x->link, y = y->link) {
		if (x->jmp.type != y->jmp.type
		|| !sameref(a, ka, x->jmp.arg, b, kb, y->jmp.arg))
			why = "a jump differs";
		for (p = x->phi, q = y->phi; p && q && !why; p = p->link, q = q->link) {
			if (!req(p->to, q->to) || p->narg != q->narg)
				why = "a phi differs";
			for (k = 0; k < p->narg && !why; k++)
				if (!sameref(a, ka, p->arg[k], b, kb, q->arg[k]))
					why = "a phi argument differs";
		}
		if (!why && (p || q))
			why = "a phi differs";
		ie = &x->ins[x->nins];
		je = &y->ins[y->nins];
		for (i = x->ins, j = y->ins; !why;) {
			i = next(i, ie, ka);
			j = next(j, je, kb);
			if (!i || !j) {
				if (i || j)
					why = "an instruction is missing";
				break;
			}
			if (i->op != j->op || i->cls != j->cls || !req(i->to, j->to)
			|| !sameref(a, ka, i->arg[0], b, kb, j->arg[0])
			|| !sameref(a, ka, i->arg[1], b, kb, j->arg[1]))
				why = "an instruction differs";
			i++;
			j++;
		}
	}
	if (!why && (x || y))
		why = "a block is missing";
	free(ka);
	free(kb);
	return why;
}

/* ---- rotloops ---- */

static int
sameins(Fn *fa, Ins *i, Fn *fb, Ins *j)
{
	Mem *ma, *mb;
	int k;

	if (i->op != j->op || i->cls != j->cls || !req(i->to, j->to))
		return 0;
	for (k = 0; k < 2; k++) {
		if (rtype(i->arg[k]) == RMem && rtype(j->arg[k]) == RMem) {
			ma = &fa->mem[i->arg[k].val];
			mb = &fb->mem[j->arg[k].val];
			if (!req(ma->base, mb->base) || !req(ma->index, mb->index)
			|| ma->scale != mb->scale || ma->offset.type != mb->offset.type
			|| ma->offset.bits.i != mb->offset.bits.i)
				return 0;
			continue;
		}
		if (!req(i->arg[k], j->arg[k]))
			return 0;
	}
	return 1;
}

/* the index of each block of fn, in link order, by id */
static Blk **
blocks(Fn *fn, uint *n)
{
	Blk *b, **v;
	uint k;

	for (k = 0, b = fn->start; b; b = b->link)
		k++;
	v = emalloc((k + 1) * sizeof v[0]);
	for (k = 0, b = fn->start; b; b = b->link)
		v[k++] = b;
	*n = k;
	return v;
}

static uint
bindex(Blk **v, uint n, Blk *b)
{
	uint k;

	if (!b)
		return -1u;
	for (k = 0; k < n; k++)
		if (v[k] == b)
			return k;
	return -2u;
}

/* rotloops: after a's blocks, b's are the same, but a latch ending in
 * jmp H may end in a copy of H instead (H's instructions, H's jump and
 * successors); 0 when so, else why not */
char *
tv_struct_rot(Fn *a, Fn *b)
{
	Blk **va, **vb, *x, *y, *h;
	uint na, nb, k, m;
	char *why;

	va = blocks(a, &na);
	vb = blocks(b, &nb);
	why = 0;
	if (na != nb)
		why = "a block is missing";
	for (k = 0; k < na && !why; k++) {
		x = va[k];
		y = vb[k];
		if (x->phi || y->phi) {
			why = "a phi after register allocation";
			break;
		}
		/* y is x, or x rotated through its jmp target */
		h = 0;
		if (y->nins != x->nins || y->jmp.type != x->jmp.type
		|| bindex(vb, nb, y->s1) != bindex(va, na, x->s1)) {
			if (x->jmp.type != Jjmp || !(h = x->s1)) {
				why = "a block changed";
				break;
			}
		}
		if (!h) {
			for (m = 0; m < x->nins && !why; m++)
				if (!sameins(a, &x->ins[m], b, &y->ins[m]))
					why = "an instruction differs";
			if (!why && (!req(x->jmp.arg, y->jmp.arg)
			|| bindex(vb, nb, y->s2) != bindex(va, na, x->s2)
			|| x->nsw != y->nsw))
				why = "a jump differs";
			for (m = 0; m < x->nsw && !why; m++)
				if (bindex(vb, nb, y->sw[m]) != bindex(va, na, x->sw[m]))
					why = "a switch differs";
			continue;
		}
		/* rotated: x's instructions, then h's, then h's jump */
		if (y->nins != x->nins + h->nins) {
			why = "a rotated block has other instructions";
			break;
		}
		for (m = 0; m < x->nins && !why; m++)
			if (!sameins(a, &x->ins[m], b, &y->ins[m]))
				why = "a rotated block's own instruction differs";
		for (m = 0; m < h->nins && !why; m++)
			if (!sameins(a, &h->ins[m], b, &y->ins[x->nins + m]))
				why = "a rotated block's copy of the header differs";
		if (!why && (y->jmp.type != h->jmp.type || !req(y->jmp.arg, h->jmp.arg)
		|| bindex(vb, nb, y->s1) != bindex(va, na, h->s1)
		|| bindex(vb, nb, y->s2) != bindex(va, na, h->s2) || h->nsw))
			why = "a rotated block's jump is not the header's";
	}
	free(va);
	free(vb);
	return why;
}
