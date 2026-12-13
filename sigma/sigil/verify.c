#include "all.h"
#include "sigil.h"

/* sigIL SSA verifier (book 28.7).  S070-S073 are IR-level checks that
 * run on the freshly-parsed function (after fillcfg/filluse/filldom,
 * before any optimization or codegen); S074 (load/store type mismatch)
 * and S075 (chk on a non-pointer) are checked in the frontend
 * (parse_sigil.c) where the SigilType information still lives.
 *
 * The checks (28.7, diagnostics table 28.10):
 *   S070 — dominance: every use is dominated by its definition
 *   S071 — type consistency: operand classes match the op's argcls
 *   S072 — block termination: every block ends with a terminator
 *   S073 — phi completeness: phis have an entry per predecessor
 *
 * The code models QBE's own ssacheck/typecheck, but reports through the
 * book's S-coded diagnostic channel so callers/tests can assert on the
 * failure mode instead of a bare error string. */

/* Mirrors the file-local class constants in parse.c (Ke/Km are used by
 * optab[].argcls, which the T() macro in ops.h expands at compile time). */
enum {
	Ke = -2, /* erroneous mode */
	Km = Kl, /* memory pointer */
};


static int
usecheck(Ref r, int k, Fn *fn)
{
	return rtype(r) != RTmp || fn->tmp[r.val].cls == k
		|| (fn->tmp[r.val].cls == Kl && k == Kw);
}

/* S070: every use of a temporary must be dominated by a reaching
 * definition.  The frontend emits pre-SSA IR (ssa() renames/versions
 * temps later), so a temp may legitimately have several definitions in
 * different blocks; the check is that each use has SOME definition
 * whose block dominates the use (and, within the same block, that
 * appears before the use).
 *
 * Each temp's definitions are collected once, and the dominator tree is
 * numbered (pre/post order) so a block-dominance query is two compares;
 * a use is checked against its temp's definitions only. */
typedef struct DefSite DefSite;
struct DefSite {
	uint bid;
	int ins;          /* index in the block, -1 for a phi */
	DefSite *next;
};

static uint *dpre, *dpost;
static DefSite **defs;

static void
number_dom(Fn *fn)
{
	Blk **stk, *b, *c;
	uint *next;
	uint n, sp, t;

	n = fn->nblk;
	dpre = alloc(n * sizeof dpre[0]);
	dpost = alloc(n * sizeof dpost[0]);
	stk = alloc((n + 1) * sizeof stk[0]);
	next = alloc(n * sizeof next[0]);
	t = 0;
	for (b=fn->start; b; b=b->link) {
		if (b->idom)
			continue; /* a root of the dominator forest */
		sp = 0;
		stk[sp++] = b;
		dpre[b->id] = t++;
		next[b->id] = 0;
		while (sp) {
			b = stk[sp-1];
			/* the next child not yet visited */
			for (c=b->dom, n=0; c && n < next[b->id]; c=c->dlink, n++)
				;
			if (c) {
				next[b->id]++;
				dpre[c->id] = t++;
				next[c->id] = 0;
				stk[sp++] = c;
			} else {
				dpost[b->id] = t++;
				sp--;
			}
		}
		b = stk[0];
	}
}

/* does block a dominate block b (a != b)? */
static int
dom_num(uint a, uint b)
{
	return dpre[a] < dpre[b] && dpost[b] < dpost[a];
}

static void
check_uses(Fn *fn, Ref r)
{
	Tmp *t = &fn->tmp[r.val];
	Use *u;
	DefSite *d;
	Blk *bu;
	int ui, ok;

	for (u=t->use; u<&t->use[t->nuse]; u++) {
		if (u->type == UPhi)
			continue; /* phi args are handled with the phis */
		bu = fn->rpo[u->bid];
		ui = u->type == UIns ? (int)(u->u.ins - bu->ins) : -1;
		ok = 0;
		for (d=defs[r.val]; d && !ok; d=d->next)
			if (d->bid == u->bid)
				/* same block: a phi, or an ins before the use (a
				 * UJmp use is the terminator: every ins precedes it) */
				ok = d->ins < 0 || ui < 0 || d->ins < ui;
			else
				ok = dom_num(d->bid, u->bid);
		if (!ok)
			verr(SDomViolation,
				"temporary %%%s is used before "
				"definition in @%s (dominance)",
				t->name, fn->rpo[u->bid]->name);
	}
}

static void
add_def(uint tv, uint bid, int ins)
{
	DefSite *d = alloc(sizeof *d), **pp;

	d->bid = bid;
	d->ins = ins;
	d->next = 0;
	for (pp=&defs[tv]; *pp; pp=&(*pp)->next)
		;
	*pp = d;
}

static void
check_dominance(Fn *fn)
{
	Ins *i;
	Phi *p;
	Blk *b;
	uchar *done;

	number_dom(fn);
	defs = alloc(fn->ntmp * sizeof defs[0]);
	done = alloc(fn->ntmp);
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			if (rtype(p->to) == RTmp)
				add_def(p->to.val, b->id, -1);
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp)
				add_def(i->to.val, b->id, (int)(i - b->ins));
	}
	/* in the order the old per-definition walk reported in */
	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			if (!done[p->to.val]) {
				done[p->to.val] = 1;
				check_uses(fn, p->to);
			}
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && !done[i->to.val]) {
				done[i->to.val] = 1;
				check_uses(fn, i->to);
			}
	}
}

/* S076: every temporary that is used must be defined somewhere.  A
 * temp that is read but never written (no instruction or phi has it as
 * its `to`) cannot be resolved, no matter where it is used. */
static void
check_undefined(Fn *fn)
{
	int t;

	for (t = Tmp0; t < fn->ntmp; t++) {
		if (fn->tmp[t].ndef == 0 && fn->tmp[t].nuse > 0)
			verr(SUndefTemp,
				"temporary %%%s is used but never defined",
				fn->tmp[t].name ? fn->tmp[t].name : "?");
	}
}

/* S071: every operand must have the class the instruction expects. */
static void
check_types(Fn *fn)
{
	Blk *b;
	Phi *p;
	Ins *i;
	Tmp *t;
	Ref r;
	uint n;
	int k;

	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link) {
			t = &fn->tmp[p->to.val];
			for (n=0; n<p->narg; n++)
				if (!usecheck(p->arg[n], t->cls, fn))
					verr(STypeMismatch,
						"invalid type for operand %%%s "
						"in phi %%%s",
						fn->tmp[p->arg[n].val].name,
						t->name);
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (i->op == Osyscall)
				continue; /* operands are the Osysarg chain */
			for (n=0; n<2; n++) {
				k = argcls(i, n);
				r = i->arg[n];
				t = &fn->tmp[r.val];
				if (k == Ke)
					verr(STypeMismatch,
						"invalid instruction type in %s",
						optab[i->op].name);
				if (rtype(r) == RType)
					continue;
				if (rtype(r) != -1 && k == Kx)
					verr(STypeMismatch,
						"no %s operand expected in %s",
						n == 1 ? "second" : "first",
						optab[i->op].name);
				if (rtype(r) == -1 && k != Kx)
					verr(STypeMismatch,
						"missing %s operand in %s",
						n == 1 ? "second" : "first",
						optab[i->op].name);
				if (!usecheck(r, k, fn))
					verr(STypeMismatch,
						"invalid type for %s operand %%%s in %s",
						n == 1 ? "second" : "first",
						t->name, optab[i->op].name);
			}
		}
		r = b->jmp.arg;
		if (isret(b->jmp.type)) {
			if (b->jmp.type == Jretc)
				k = PCLS;
			else if (b->jmp.type >= Jretsb)
				k = Kw;
			else
				k = b->jmp.type - Jretw;
			if (!usecheck(r, k, fn))
				verr(STypeMismatch,
					"invalid type for return argument %%%s in @%s",
					fn->tmp[r.val].name, b->name);
		}
		if ((b->jmp.type == Jjnz && !usecheck(r, Kw, fn))
		|| (b->jmp.type == Jswitch && !usecheck(r, Kl, fn)))
			verr(STypeMismatch,
				"invalid type for jump argument %%%s in @%s",
				fn->tmp[r.val].name, b->name);
	}
}

/* S072: every block ends with exactly one terminator, and every
 * referenced block has been defined. */
static void
check_terminators(Fn *fn)
{
	Blk *b;
	uint k;

	for (b=fn->start; b; b=b->link) {
		if (b->jmp.type == Jxxx)
			verr(SNoTerminator,
				"block @%s is missing a terminator",
				b->name);
		if (b->s1 && b->s1->jmp.type == Jxxx)
			verr(SNoTerminator,
				"block @%s is used undefined",
				b->s1->name);
		if (b->s2 && b->s2->jmp.type == Jxxx)
			verr(SNoTerminator,
				"block @%s is used undefined",
				b->s2->name);
		for (k=0; k<b->nsw; k++)
			if (b->sw[k]->jmp.type == Jxxx)
				verr(SNoTerminator,
					"block @%s is used undefined",
					b->sw[k]->name);
	}
}

static int
issw_(Blk *p, Blk *b)
{
	uint k;

	for (k=0; k<p->nsw; k++)
		if (p->sw[k] == b)
			return 1;
	return 0;
}

/* S073: every phi has exactly one entry per predecessor block.  Runs on
 * the raw CFG (pre-fillcfg): preds are computed directly from the s1/s2
 * links, because fillcfg's fixphis asserts (rather than reporting) on a
 * phi whose args name no actual predecessor. */
static void
check_phis(Fn *fn)
{
	Blk *b, *p;
	Phi *ph;
	uint n;

	for (b=fn->start; b; b=b->link) {
		if (!b->phi)
			continue;
		for (ph=b->phi; ph; ph=ph->link) {
			/* count actual predecessors of b */
			uint npred = 0, matched = 0;
			for (p=fn->start; p; p=p->link)
				if ((p->s1 && p->s1 == b)
				 || (p->s2 && p->s2 == b)
				 || issw_(p, b)) {
					npred++;
					for (n=0; n<ph->narg; n++)
						if (ph->blk[n] == p) {
							matched++;
							break;
						}
				}
			if (matched != npred || npred != ph->narg)
				verr(SPhiIncomplete,
					"phi %%%s in @%s does not have one entry "
					"per predecessor",
					fn->tmp[ph->to.val].name, b->name);
		}
	}
}

/* Entry point: S072-S073, run before fillcfg on the raw CFG. */
void
verify_pre(Fn *fn)
{
	check_terminators(fn);
	check_phis(fn);
}

/* Entry point: S070-S071.  Requires rpo, preds, dom, and use info
 * (i.e. call after fillcfg/filluse/filldom). */
void
verify(Fn *fn)
{
	check_dominance(fn);
	check_undefined(fn);
	check_types(fn);
}

static int
sigil_address_type(SigilType *ty)
{
	return sigil_type_is_address(ty);
}

/* Verify that the exact type attached to each sigIL definition survived SSA
 * renaming, and that pointer/aggregate values entering a phi agree with its
 * joined type. This runs after ssa(), when every phi input names a concrete
 * reaching definition rather than a pre-SSA source variable. */
void
verify_sigil_ssa(Fn *fn)
{
	Blk *b;
	Phi *p;
	Ins *i;
	SigilType *dst, *src;
	Ref r;

	for (b=fn->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link) {
			dst = fn->tmp[p->to.val].sigil_ty;
			if (!p->sigil_ty) {
				if (sigil_address_type(dst))
					verr(STypeMismatch,
						"pointer type metadata was lost on SSA phi %%%s",
						fn->tmp[p->to.val].name);
				continue;
			}
			if (!dst || !sigil_type_equal(dst, p->sigil_ty)) {
				if (sigil_address_type(p->sigil_ty))
					verr(STypeMismatch,
						"pointer type metadata was lost on SSA phi %%%s",
						fn->tmp[p->to.val].name);
				continue;
			}
			for (uint n=0; n<p->narg; n++) {
				r = p->arg[n];
				if (rtype(r) != RTmp)
					continue; /* constants and symbol addresses have no Tmp */
				src = fn->tmp[r.val].sigil_ty;
				if (!src) {
					if (sigil_address_type(dst))
						verr(STypeMismatch,
							"pointer type metadata is missing from SSA phi "
							"input %%%s for %%%s",
							fn->tmp[r.val].name,
							fn->tmp[p->to.val].name);
					continue;
				}
				if ((sigil_address_type(src) || sigil_address_type(dst))
				&& !sigil_value_compatible(src, dst))
					verr(STypeMismatch,
						"SSA phi %%%s merges incompatible pointer or "
						"aggregate value types",
						fn->tmp[p->to.val].name);
			}
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (rtype(i->to) == RTmp) {
				dst = fn->tmp[i->to.val].sigil_ty;
				if (sigil_address_type(dst)
				&& (!i->sigil_ty || !sigil_type_equal(dst, i->sigil_ty)))
					verr(STypeMismatch,
						"pointer type metadata was lost on SSA definition %%%s",
						fn->tmp[i->to.val].name);
				if (sigil_address_type(i->sigil_ty)
				&& (!dst || !sigil_type_equal(dst, i->sigil_ty)))
					verr(STypeMismatch,
						"SSA definition %%%s has inconsistent pointer metadata",
						fn->tmp[i->to.val].name);
			}
			for (uint a=0; a<2; a++) {
				if (!sigil_address_type(i->sigil_arg_ty[a])
				|| rtype(i->arg[a]) != RTmp)
					continue;
				src = fn->tmp[i->arg[a].val].sigil_ty;
				if (!src || !sigil_value_compatible(src, i->sigil_arg_ty[a]))
					verr(STypeMismatch,
						"optimizer changed address-carried operand type in %s argument %u",
					rtype(i->to) == RTmp && i->to.val < fn->ntmp
						? fn->tmp[i->to.val].name : "<instruction>",
					a);
			}
		}
	}
}
