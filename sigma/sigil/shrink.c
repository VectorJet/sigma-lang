#include "all.h"

/* Shrink-wrapping (llvm-project/llvm/lib/CodeGen/ShrinkWrap.cpp, cut down):
 * the frame (frame record, slots, callee-saved registers) is set up in
 * the nearest common dominator S of the blocks that need it, when S is
 * in no loop, rather than on entry, so an early return skips it. Every
 * return S dominates has the epilogue; one it does not must be
 * unreachable from S, and returns bare. A block whose one call is a tail
 * call (tail says so, for a target that has them) needs none of it: it
 * branches away as an early return would. NULL: the frame goes on entry. */
static int
needsframe(Fn *fn, Blk *b, int *rclob, int (*tail)(Blk *, void *), void *arg)
{
	Ins *i;
	int *r, k;
	Ref a;

	for (i=b->ins; i<&b->ins[b->nins]; i++) {
		if (i->op == Ocall && tail && tail(b, arg)) {
			tail = 0; /* the one call, a branch once the frame is down */
			continue;
		}
		if (i->op == Ocall || i->op == Osyscall || i->op == Oaddr
		|| i->op == Osalloc)
			return 1;
		for (k=0; k<3; k++) {
			a = k == 2 ? i->to : i->arg[k];
			if (rtype(a) == RSlot)
				return 1;
			/* amd64: an addressing mode's base or index */
			if (rtype(a) == RMem) {
				Mem *m = &fn->mem[a.val];
				if (rtype(m->base) == RSlot)
					return 1;
				for (r=rclob; *r>=0; r++)
					if ((fn->reg & BIT(*r))
					&& ((rtype(m->base) == RTmp && m->base.val == (uint)*r)
					 || (rtype(m->index) == RTmp && m->index.val == (uint)*r)))
						return 1;
			}
			if (rtype(a) == RTmp)
				for (r=rclob; *r>=0; r++)
					if (a.val == (uint)*r && (fn->reg & BIT(*r)))
						return 1;
		}
	}
	if (rtype(b->jmp.arg) == RTmp)
		for (r=rclob; *r>=0; r++)
			if (b->jmp.arg.val == (uint)*r && (fn->reg & BIT(*r)))
				return 1;
	return 0;
}

Blk *
shrinkwrap(Fn *fn, int *rclob, int (*tail)(Blk *, void *), void *arg)
{
	Blk *b, *s, *a, *c, **stack;
	uchar *seen;
	uint sp, k;

	if (gflag || optlevel < 2 || fn->vararg || fn->dynalloc || skip("shrinkwrap"))
		return NULL;
	fillcfg(fn);
	/* simpljmp sends every return through one empty ret0 block, which
	 * the early exits and the framed body then share: each predecessor
	 * gets a ret0 of its own (a block ending in ret0 needs no frame) */
	for (b=fn->start; b; b=b->link) {
		if (b->nins || b->jmp.type != Jret0 || b->npred < 2)
			continue;
		for (k=1; k<b->npred; k++) {
			Blk *p = b->pred[k], *nb;
			uint j;

			nb = newblk();
			nb->name = strf(PFn, "%s_r%u", b->name, k);
			nb->jmp.type = Jret0;
			nb->loop = p->loop;
			nb->link = p->link;
			p->link = nb;
			fn->nblk++;
			for (j=0; j<NSUCC(p); j++)
				if (*SUCCP(p, j) == b)
					*SUCCP(p, j) = nb;
		}
	}
	fillcfg(fn);
	filldom(fn);
	s = NULL;
	for (b=fn->start; b; b=b->link) {
		if (!needsframe(fn, b, rclob, tail, arg))
			continue;
		if (!s) {
			s = b;
			continue;
		}
		/* nearest common dominator */
		for (a=s; a; a=a->idom) {
			for (c=b; c; c=c->idom)
				if (c == a)
					break;
			if (c)
				break;
		}
		s = a;
	}
	if (!s || s == fn->start || s->loop > 1)
		return NULL;
	/* no return S does not dominate is reachable from S */
	seen = emalloc(fn->nblk);
	memset(seen, 0, fn->nblk);
	stack = emalloc(fn->nblk * sizeof stack[0]);
	sp = 0;
	stack[sp++] = s;
	seen[s->id] = 1;
	while (sp) {
		b = stack[--sp];
		if (b->jmp.type >= Jretw && b->jmp.type <= Jret0 && !dom(s, b)) {
			free(seen);
			free(stack);
			return NULL;
		}
		for (k=0; k<NSUCC(b); k++) {
			c = *SUCCP(b, k);
			if (c && !seen[c->id]) {
				seen[c->id] = 1;
				stack[sp++] = c;
			}
		}
	}
	free(seen);
	free(stack);
	return s;
}
