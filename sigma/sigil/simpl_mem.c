#include "all.h"
#include "sigil.h"

/* simpl's memory passes, split from simpl.c: blitloop (a copy loop becomes
 * a loop of word moves) and memcall (small constant memcpy/memset/memcmp) */

/*
 * A big forward blit (an aggregate returned or passed by value: a Result of
 * a few KB) is a loop, not sz/8 load-store pairs: the block is split at it,
 *     b:    ...before            jmp hdr
 *     hdr:  o = phi [b 0] [body o2]; c = o < n8; jnz c body cont
 *     body: *(dst+o) = *(src+o); o2 = o + 8; jmp hdr
 *     cont: the bytes past n8, ...after, b's jump
 * and b's successors see cont where they saw b. Code size, and the time
 * every later pass (and an emulator's translator) spends on it, falls.
 */
enum { BlitLoop = 256 };

void
blitloop(Fn *fn)
{
	Blk *b, *hdr, *body, *cont, *s;
	Ins *i;
	Phi *p, *ph;
	Ref src, dst, off, off2, c, sa, da, v;
	int sz, align, n8;
	uint k, a, j;

	if (SIGIL_PTRSZ != 8)
		return;
	for (b = fn->start; b; b = b->link) {
		for (k = 0; k + 1 < b->nins; k++) {
			i = &b->ins[k];
			if (i->op != Oblit0 || (i + 1)->op != Oblit1)
				continue;
			sz = rsval((i + 1)->arg[0]);
			align = rtype((i + 1)->arg[1]) == RInt ? rsval((i + 1)->arg[1]) : 0;
			if (sz < BlitLoop || (align > 0 && align < 8))
				continue;
			src = i->arg[0];
			dst = i->arg[1];
			n8 = sz & ~7;
			hdr = newblk();
			body = newblk();
			cont = newblk();
			hdr->name = "blit.hdr";
			body->name = "blit.body";
			cont->name = "blit.cont";
			/* cont: the tail bytes, the rest of b, b's jump */
			cont->jmp = b->jmp;
			cont->s1 = b->s1;
			cont->s2 = b->s2;
			cont->sw = b->sw;
			cont->nsw = b->nsw;
			{
				Ins *tail = vnew(0, sizeof(Ins), PFn);
				uint nt = 0;
				int left = sz - n8, o = n8;
				static struct { int st, ld, cls, size; } pc[] = {
					{ Ostorew, Oload, Kw, 4 },
					{ Ostoreh, Oloaduh, Kw, 2 },
					{ Ostoreb, Oloadub, Kw, 1 },
				};
				for (a = 0; a < 3; a++)
					for (; left >= pc[a].size; left -= pc[a].size, o += pc[a].size) {
						Ref r = newtmp("blt", pc[a].cls, fn);
						Ref r1 = newtmp("blt", Kl, fn);
						Ref r2 = newtmp("blt", Kl, fn);
						Ins t = {0};
						t.op = Oadd; t.cls = Kl; t.to = r1; t.arg[0] = src; t.arg[1] = getcon(o, fn);
						vgrow(&tail, ++nt); tail[nt - 1] = t;
						t.op = pc[a].ld; t.cls = pc[a].cls; t.to = r; t.arg[0] = r1; t.arg[1] = R;
						vgrow(&tail, ++nt); tail[nt - 1] = t;
						t.op = Oadd; t.cls = Kl; t.to = r2; t.arg[0] = dst; t.arg[1] = getcon(o, fn);
						vgrow(&tail, ++nt); tail[nt - 1] = t;
						t.op = pc[a].st; t.cls = Kw; t.to = R; t.arg[0] = r; t.arg[1] = r2;
						vgrow(&tail, ++nt); tail[nt - 1] = t;
					}
				for (j = k + 2; j < b->nins; j++) {
					vgrow(&tail, ++nt);
					tail[nt - 1] = b->ins[j];
				}
				idup(cont, tail, nt);
			}
			/* b's successors now come from cont */
			for (a = 0; a < 2 + cont->nsw; a++) {
				s = a == 0 ? cont->s1 : a == 1 ? cont->s2 : cont->sw[a - 2];
				if (!s)
					continue;
				for (ph = s->phi; ph; ph = ph->link)
					for (j = 0; j < ph->narg; j++)
						if (ph->blk[j] == b)
							ph->blk[j] = cont;
			}
			/* hdr */
			off = newtmp("blt", Kl, fn);
			off2 = newtmp("blt", Kl, fn);
			c = newtmp("blt", Kw, fn);
			p = alloc(sizeof *p);
			p->cls = Kl;
			p->to = off;
			p->narg = 2;
			p->arg = vnew(2, sizeof p->arg[0], PFn);
			p->blk = vnew(2, sizeof p->blk[0], PFn);
			p->arg[0] = getcon(0, fn);
			p->blk[0] = b;
			p->arg[1] = off2;
			p->blk[1] = body;
			hdr->phi = p;
			{
				Ins t = {0};
				t.op = Ocsltl; t.cls = Kw; t.to = c; t.arg[0] = off; t.arg[1] = getcon(n8, fn);
				idup(hdr, &t, 1);
			}
			hdr->jmp.type = Jjnz;
			hdr->jmp.arg = c;
			hdr->s1 = body;
			hdr->s2 = cont;
			/* body */
			sa = newtmp("blt", Kl, fn);
			da = newtmp("blt", Kl, fn);
			v = newtmp("blt", Kl, fn);
			{
				Ins bi[5] = {{0}};
				bi[0].op = Oadd; bi[0].cls = Kl; bi[0].to = sa; bi[0].arg[0] = src; bi[0].arg[1] = off;
				bi[1].op = Oload; bi[1].cls = Kl; bi[1].to = v; bi[1].arg[0] = sa; bi[1].arg[1] = R;
				bi[2].op = Oadd; bi[2].cls = Kl; bi[2].to = da; bi[2].arg[0] = dst; bi[2].arg[1] = off;
				bi[3].op = Ostorel; bi[3].cls = Kw; bi[3].to = R; bi[3].arg[0] = v; bi[3].arg[1] = da;
				bi[4].op = Oadd; bi[4].cls = Kl; bi[4].to = off2; bi[4].arg[0] = off; bi[4].arg[1] = getcon(8, fn);
				idup(body, bi, 5);
			}
			body->jmp.type = Jjmp;
			body->s1 = hdr;
			/* b: up to the blit, then the loop */
			b->nins = k;
			b->jmp.type = Jjmp;
			b->jmp.arg = R;
			b->s1 = hdr;
			b->s2 = 0;
			b->sw = 0;
			b->nsw = 0;
			cont->link = b->link;
			body->link = cont;
			hdr->link = body;
			b->link = hdr;
			fn->nblk += 3;
			break; /* cont is visited next: it may hold more blits */
		}
	}
}

/*
 * memcpy and memset of a small constant size (C's `memcpy(&w, p, 8)`, a
 * word read without an aliasing cast) become loads and stores, before the
 * slots are promoted: the copied-to local becomes a register. They were
 * libc calls, and the call made every value in memory reload after it.
 */
enum { MemCallMax = 64, MemCmpMax = 16, MemCmpMaxByte = 8 };

static int
memcon(Fn *fn, Ref r, int64_t *v)
{
	Tmp *t;
	int n, ext;

	/* through copies and 32-bit extensions: C's int-to-size_t */
	ext = 0;
	for (n = 0; rtype(r) == RTmp; n++) {
		t = &fn->tmp[r.val];
		if (n == 4 || t->ndef != 1 || !t->def)
			return 0;
		switch (t->def->op) {
		case Ocopy: break;
		case Oextsw: if (!ext) ext = 1; break;
		case Oextuw: if (!ext) ext = 2; break;
		default: return 0;
		}
		r = t->def->arg[0];
	}
	if (rtype(r) != RCon || fn->con[r.val].type != CBits)
		return 0;
	*v = fn->con[r.val].bits.i;
	if (ext == 1)
		*v = (int32_t)*v;
	else if (ext == 2)
		*v = (uint32_t)*v;
	return 1;
}

static void
memput(Ins **pnv, uint *pnn, int op, int k, Ref to, Ref a0, Ref a1)
{
	Ins *i;

	vgrow(pnv, ++*pnn);
	i = &(*pnv)[*pnn - 1];
	memset(i, 0, sizeof *i);
	i->op = op;
	i->cls = k;
	i->to = to;
	i->arg[0] = a0;
	i->arg[1] = a1;
	i->anyalias = isload(op) || isstore(op);
}

/* is every use of r a test against 0 (ceq/cne w with 0): memcmp's sign
 * is not needed, only whether it is 0 */
static int
zerotest(Fn *fn, Ref r)
{
	Tmp *t;
	Use *u;
	Ins *i;
	int64_t z;

	if (rtype(r) != RTmp)
		return 0;
	t = &fn->tmp[r.val];
	if (t->nuse == 0)
		return 0;
	for (u = t->use; u < &t->use[t->nuse]; u++) {
		if (u->type != UIns)
			return 0;
		i = u->u.ins;
		if (i->op != Oceqw && i->op != Ocnew)
			return 0;
		if (!(req(i->arg[0], r) && memcon(fn, i->arg[1], &z) && z == 0)
		&& !(req(i->arg[1], r) && memcon(fn, i->arg[0], &z) && z == 0))
			return 0;
	}
	return 1;
}

/* memcmp(a, b, n) == 0, n small and constant: xor of the loaded words,
 * or'ed together; the call's result becomes that != 0. Byte loads where
 * unaligned words trap or are emulated (rv64, 32-bit arm). */
static void
memcmpput(Fn *fn, Ins **pnv, uint *pnn, Ref to, Ref a, Ref b, int64_t n)
{
	static struct { int ld, size; } tbl[] = {
		{ Oload, 8 }, { Oloaduw, 4 }, { Oloaduh, 2 }, { Oloadub, 1 },
	};
	Ref acc, p, q, x, y, z;
	int t, off, sz;

	acc = R;
	off = 0;
	t = SIGIL_PTRSZ == 4 || strncmp(T.name, "rv64", 4) == 0 ? 3 : 0;
	for (; n; t++)
		for (sz = tbl[t].size; n >= sz; n -= sz, off += sz) {
			p = newtmp("mc", PCLS, fn);
			memput(pnv, pnn, Oadd, PCLS, p, a, getcon(off, fn));
			x = newtmp("mc", Kl, fn);
			memput(pnv, pnn, tbl[t].ld, Kl, x, p, R);
			q = newtmp("mc", PCLS, fn);
			memput(pnv, pnn, Oadd, PCLS, q, b, getcon(off, fn));
			y = newtmp("mc", Kl, fn);
			memput(pnv, pnn, tbl[t].ld, Kl, y, q, R);
			z = newtmp("mc", Kl, fn);
			memput(pnv, pnn, Oxor, Kl, z, x, y);
			if (!req(acc, R)) {
				x = newtmp("mc", Kl, fn);
				memput(pnv, pnn, Oor, Kl, x, acc, z);
				z = x;
			}
			acc = z;
		}
	memput(pnv, pnn, Ocnel, Kw, to, req(acc, R) ? getcon(0, fn) : acc, getcon(0, fn));
	/* every use tests the result against 0 (zerotest): test acc itself,
	 * so isel branches on the compare (no cset, then cbz) */
	if (!req(acc, R) && rtype(to) == RTmp) {
		Tmp *tt = &fn->tmp[to.val];
		Use *u;

		for (u = tt->use; u < &tt->use[tt->nuse]; u++) {
			Ins *ui = u->u.ins;
			ui->op = ui->op == Oceqw ? Oceql : Ocnel;
			ui->arg[0] = acc;
			ui->arg[1] = getcon(0, fn);
		}
	}
}

void
memcall(Fn *fn)
{
	static struct { int st, ld, cls, size; } tbl[] = {
		{ Ostorel, Oload,   Kl, 8 },
		{ Ostorew, Oload,   Kw, 4 },
		{ Ostoreh, Oloaduh, Kw, 2 },
		{ Ostoreb, Oloadub, Kw, 1 },
	};
	Blk *b;
	Ins *i, *nv;
	uint nn, k;
	int set, cmp, zero, any, here, t, off, sz, na;
	int64_t n, c;
	uint64_t fill;
	Con *cn;
	char *nm;
	Ref d, s, a, v;

	if (skip("memcall"))
		return;
	any = 0;
	for (b = fn->start; b; b = b->link) {
		nv = 0;
		nn = 0;
		here = 0;
		for (k = 0; k < b->nins; k++) {
			i = &b->ins[k];
			if (i->op != Ocall || rtype(i->arg[0]) != RCon || !req(i->arg[1], R))
				goto keep;
			cn = &fn->con[i->arg[0].val];
			if (cn->type != CAddr || cn->bits.i != 0)
				goto keep;
			nm = str(cn->sym.id);
			set = strcmp(nm, "memset") == 0;
			cmp = strcmp(nm, "memcmp") == 0 || strcmp(nm, "bcmp") == 0;
			/* the runtime's own, which sigc calls for every field or
			 * element it copies or clears: they look at the alignment
			 * for the targets where an unaligned word traps */
			zero = 0;
			if (strncmp(nm, "__sigma_mem", 11) == 0) {
				if (SIGIL_PTRSZ != 8 || strncmp(T.name, "rv64", 4) == 0
				|| skip("rtmemcall"))
					goto keep;
				zero = strcmp(nm, "__sigma_memzero") == 0;
				if (!zero && strcmp(nm, "__sigma_memcpy") != 0)
					goto keep;
				set = zero;
			} else if (!set && !cmp && strcmp(nm, "memcpy") != 0)
				goto keep;
			na = zero ? 2 : 3;
			if (k < na || (k > na && isarg(b->ins[k - na - 1].op)))
				goto keep;
			if (b->ins[k - na].op != Oarg || b->ins[k - 2].op != Oarg
			|| b->ins[k - 1].op != Oarg
			|| !memcon(fn, b->ins[k - 1].arg[0], &n) || n < 0 || n > MemCallMax)
				goto keep;
			if (cmp && (n > (SIGIL_PTRSZ == 4 || strncmp(T.name, "rv64", 4) == 0
			? MemCmpMaxByte : MemCmpMax) || i->cls != Kw || !zerotest(fn, i->to)))
				goto keep;
			c = 0;
			if (set && !zero && !memcon(fn, b->ins[k - 2].arg[0], &c))
				goto keep;
			if (!here) {
				/* the instructions so far, but the arguments */
				nv = vnew(b->nins + 32, sizeof(Ins), PFn);
				memcpy(nv, b->ins, k * sizeof(Ins));
				nn = k;
				here = 1;
			}
			nn -= na;
			d = b->ins[k - na].arg[0];
			s = b->ins[k - 2].arg[0];
			if (cmp) {
				memcmpput(fn, &nv, &nn, i->to, d, s, n);
				any = 1;
				continue;
			}
			fill = (uint64_t)(c & 0xff) * 0x0101010101010101ull;
			off = 0;
			for (t = SIGIL_PTRSZ == 4; n; t++)
				for (sz = tbl[t].size; n >= sz; n -= sz, off += sz) {
					if (set)
						v = getcon(tbl[t].cls == Kw ? (int64_t)(uint32_t)fill : (int64_t)fill, fn);
					else {
						a = newtmp("mc", PCLS, fn);
						memput(&nv, &nn, Oadd, PCLS, a, s, getcon(off, fn));
						v = newtmp("mc", tbl[t].cls, fn);
						memput(&nv, &nn, tbl[t].ld, tbl[t].cls, v, a, R);
					}
					a = newtmp("mc", PCLS, fn);
					memput(&nv, &nn, Oadd, PCLS, a, d, getcon(off, fn));
					memput(&nv, &nn, tbl[t].st, Kw, R, v, a);
				}
			if (!req(i->to, R))
				memput(&nv, &nn, Ocopy, i->cls, i->to, d, R);
			any = 1;
			continue;
		keep:
			if (here) {
				vgrow(&nv, ++nn);
				nv[nn - 1] = *i;
			}
		}
		if (here) {
			idup(b, nv, nn);
			b->nins = nn;
		}
	}
	if (any)
		filluse(fn);
}

/* libm's floor, ceil, trunc and fabs (and the f forms) as instructions on a
 * target that has them (arm64's frintm/frintp/frintz), as gcc and clang
 * treat them as builtins: no call, so no caller-saved register is lost
 * around it (perlin's six floors per point). They never set errno.
 * Elsewhere the call stays. */
void
mathcall(Fn *fn)
{
	static const struct { char *name; int op, cls; } tab[] = {
		{"floor", Ofloor, Kd}, {"floorf", Ofloor, Ks},
		{"ceil", Oceil, Kd},   {"ceilf", Oceil, Ks},
		{"trunc", Oroundz, Kd}, {"truncf", Oroundz, Ks},
		{"fabs", Ofabs, Kd},   {"fabsf", Ofabs, Ks},
	};
	Blk *b;
	Ins *i, *a;
	Con *cn;
	char *nm;
	uint k, t;

	if (strncmp(T.name, "arm64", 5) != 0 || skip("mathcall"))
		return;
	for (b = fn->start; b; b = b->link)
		for (k = 1; k < b->nins; k++) {
			i = &b->ins[k];
			a = &b->ins[k - 1];
			if (i->op != Ocall || rtype(i->arg[0]) != RCon || !req(i->arg[1], R)
			|| a->op != Oarg || (k > 1 && isarg(b->ins[k - 2].op)))
				continue;
			cn = &fn->con[i->arg[0].val];
			if (cn->type != CAddr || cn->bits.i != 0)
				continue;
			nm = str(cn->sym.id);
			for (t = 0; t < sizeof tab / sizeof tab[0]; t++)
				if (strcmp(nm, tab[t].name) == 0)
					break;
			if (t == sizeof tab / sizeof tab[0]
			|| i->cls != tab[t].cls || a->cls != tab[t].cls)
				continue;
			i->op = tab[t].op;
			i->arg[0] = a->arg[0];
			i->arg[1] = R;
			i->sigil_arg_ty[0] = a->sigil_arg_ty[0];
			*a = (Ins){.op = Onop};
		}
}
