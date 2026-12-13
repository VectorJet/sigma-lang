#include "all.h"
#include "tv.h"

/* SIGIL_TV_SMT=<dir>: SMT-LIB (QF_BV) obligations for the pass results
 * SIGIL_VALIDATE accepted, one file per result, <dir>/<fn>.<pass>.smt2.
 * Only for functions both versions of which are acyclic, without calls,
 * memory, floats, division or undefined values: each instruction is a
 * bit-vector term over the parameters, each block a reach condition,
 * each phi an ite over its edges. The file asserts that the two results
 * differ, so a solver must answer unsat; its first line says so.
 *
 * Every value is 64 bits wide: a w value is the zero extension of its 32
 * low bits, as in the evaluator (tveval.c). */

static FILE *sf;
static char sp;  /* prefix of the version being written: 'a' or 'b' */

/* the term of a reference, 0 when it has none */
static int
sref(Fn *fn, Ref r, char *buf, size_t n)
{
	Con *c;

	if (rtype(r) == RTmp && r.val >= Tmp0) {
		snprintf(buf, n, "%c_%u", sp, r.val);
		return 1;
	}
	if (rtype(r) == RCon) {
		c = &fn->con[r.val];
		if (c->type != CBits)
			return 0;
		snprintf(buf, n, "(_ bv%llu 64)", (unsigned long long)(uint64_t)c->bits.i);
		return 1;
	}
	return 0;
}

static int
sint(int cls)
{
	return cls == Kw || cls == Kl;
}

/* can the function be written as terms? */
static int
smtable(Fn *fn)
{
	Blk *b;
	Ins *i;
	Phi *p;
	uint k;
	int op, ok;
	uchar *def;

	/* SSA only: each temp one term (not so before ssa, for sroa) */
	def = emalloc(fn->ntmp);
	ok = 1;
	for (b = fn->start; b && ok; b = b->link) {
		for (p = b->phi; p; p = p->link)
			if (rtype(p->to) == RTmp && def[p->to.val]++)
				ok = 0;
		for (i = b->ins; i < &b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && def[i->to.val]++)
				ok = 0;
	}
	free(def);
	if (!ok)
		return 0;

	for (b = fn->start; b; b = b->link) {
		for (p = b->phi; p; p = p->link) {
			if (!sint(p->cls))
				return 0;
			for (k = 0; k < p->narg; k++)
				if (rtype(p->arg[k]) == RCon && fn->con[p->arg[k].val].type != CBits)
					return 0;
		}
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			op = i->op;
			if (op == Onop || op == Odbgloc)
				continue;
			if (ispar(op) && op != Oparc && op != Opare && sint(i->cls))
				continue;
			if (!sint(i->cls) || rtype(i->to) != RTmp)
				return 0;
			switch (op) {
			case Oadd: case Osub: case Oneg: case Omul: case Oand:
			case Oor: case Oxor: case Oshl: case Oshr: case Osar:
			case Oumulh: case Osmulh: case Ocopy: case Oprov:
			case Oextsb: case Oextub: case Oextsh: case Oextuh:
			case Oextsw: case Oextuw: case Osel1:
				break;
			case Osel0:
				break;
			default:
				if (Ocmpw <= op && op <= Ocmpl1)
					break;
				return 0;
			}
			for (k = 0; k < 2; k++)
				if (rtype(i->arg[k]) == RCon && fn->con[i->arg[k].val].type != CBits)
					return 0;
		}
		switch (b->jmp.type) {
		case Jjmp: case Jjnz: case Jretw: case Jretl: case Jret0:
			break;
		default:
			return 0;
		}
	}
	return 1;
}

static char *
cmpname(int c)
{
	switch (c) {
	case Cieq: return "=";
	case Cine: return "distinct";
	case Cisge: return "bvsge";
	case Cisgt: return "bvsgt";
	case Cisle: return "bvsle";
	case Cislt: return "bvslt";
	case Ciuge: return "bvuge";
	case Ciugt: return "bvugt";
	case Ciule: return "bvule";
	case Ciult: return "bvult";
	}
	return 0;
}

/* writes the version's terms; 0 when something cannot be written. The
 * result is the term <sp>_res; the blocks are acyclic when rpo order
 * puts every predecessor first, which is checked. */
static int
swrite(Fn *fn)
{
	Blk *b;
	Ins *i;
	Phi *p;
	uint k, n, npar;
	int op, c, w;
	char a0[256], a1[256], e[1024], t[256];
	char *s;

	fillcfg(fn);
	for (b = fn->start; b; b = b->link)
		for (k = 0; k < b->npred; k++)
			if (b->pred[k]->id >= b->id)
				return 0;  /* a loop */
	for (b = fn->start; b; b = b->link) {
		/* reach: some predecessor reaches and jumps here */
		if (b == fn->start)
			fprintf(sf, "(define-fun %c_r%u () Bool true)\n", sp, b->id);
		else {
			fprintf(sf, "(define-fun %c_r%u () Bool (or false", sp, b->id);
			for (k = 0; k < b->npred; k++)
				fprintf(sf, " %c_e%u_%u", sp, b->pred[k]->id, b->id);
			fprintf(sf, "))\n");
		}
		for (p = b->phi; p; p = p->link) {
			fprintf(sf, "(define-fun %c_%u () (_ BitVec 64)", sp, p->to.val);
			/* the first edge taken; the last is the default */
			for (k = 0; k < p->narg; k++) {
				if (!sref(fn, p->arg[k], a0, sizeof a0))
					return 0;
				if (k + 1 < p->narg)
					fprintf(sf, " (ite %c_e%u_%u %s", sp, p->blk[k]->id, b->id, a0);
				else
					fprintf(sf, " %s", a0);
			}
			for (k = 1; k < p->narg; k++)
				fputc(')', sf);
			fprintf(sf, ")\n");
		}
		npar = 0;
		for (i = b->ins; i < &b->ins[b->nins]; i++) {
			op = i->op;
			if (op == Onop || op == Odbgloc || op == Osel0)
				continue;
			w = i->cls == Kl;
			if (ispar(op)) {
				snprintf(e, sizeof e, "p%u", npar++);
				switch (op) {
				case Oparsb: s = "((_ sign_extend 56) ((_ extract 7 0) %s))"; break;
				case Oparub: s = "((_ zero_extend 56) ((_ extract 7 0) %s))"; break;
				case Oparsh: s = "((_ sign_extend 48) ((_ extract 15 0) %s))"; break;
				case Oparuh: s = "((_ zero_extend 48) ((_ extract 15 0) %s))"; break;
				default: s = "%s";
				}
				snprintf(t, sizeof t, s, e);
				snprintf(e, sizeof e, "%s", t);
				goto def;
			}
			a0[0] = a1[0] = 0;
			if (!req(i->arg[0], R) && !sref(fn, i->arg[0], a0, sizeof a0))
				return 0;
			if (!req(i->arg[1], R) && !sref(fn, i->arg[1], a1, sizeof a1))
				return 0;
			if (Ocmpw <= op && op <= Ocmpl1) {
				c = op <= Ocmpw1 ? op - Ocmpw : op - Ocmpl;
				s = cmpname(c);
				if (op <= Ocmpw1)
					snprintf(e, sizeof e,
						"(ite (%s ((_ extract 31 0) %s) ((_ extract 31 0) %s)) (_ bv1 64) (_ bv0 64))",
						s, a0, a1);
				else
					snprintf(e, sizeof e,
						"(ite (%s %s %s) (_ bv1 64) (_ bv0 64))", s, a0, a1);
				goto def;
			}
			switch (op) {
			case Ocopy: case Oprov: snprintf(e, sizeof e, "%s", a0); break;
			case Oadd: snprintf(e, sizeof e, "(bvadd %s %s)", a0, a1); break;
			case Osub: snprintf(e, sizeof e, "(bvsub %s %s)", a0, a1); break;
			case Oneg: snprintf(e, sizeof e, "(bvneg %s)", a0); break;
			case Omul: snprintf(e, sizeof e, "(bvmul %s %s)", a0, a1); break;
			case Oand: snprintf(e, sizeof e, "(bvand %s %s)", a0, a1); break;
			case Oor: snprintf(e, sizeof e, "(bvor %s %s)", a0, a1); break;
			case Oxor: snprintf(e, sizeof e, "(bvxor %s %s)", a0, a1); break;
			case Oshl: case Oshr: case Osar:
				s = op == Oshl ? "bvshl" : op == Oshr ? "bvlshr" : "bvashr";
				if (w)
					snprintf(e, sizeof e, "(%s %s (bvand %s (_ bv63 64)))", s, a0, a1);
				else
					snprintf(e, sizeof e,
						"((_ zero_extend 32) (%s ((_ extract 31 0) %s) (bvand ((_ extract 31 0) %s) (_ bv31 32))))",
						s, a0, a1);
				break;
			case Oumulh: case Osmulh:
				s = op == Oumulh ? "zero_extend" : "sign_extend";
				if (w)
					snprintf(e, sizeof e,
						"((_ extract 127 64) (bvmul ((_ %s 64) %s) ((_ %s 64) %s)))",
						s, a0, s, a1);
				else
					snprintf(e, sizeof e,
						"((_ zero_extend 32) ((_ extract 63 32) (bvmul ((_ %s 32) ((_ extract 31 0) %s)) ((_ %s 32) ((_ extract 31 0) %s)))))",
						s, a0, s, a1);
				break;
			case Oextsb: snprintf(e, sizeof e, "((_ sign_extend 56) ((_ extract 7 0) %s))", a0); break;
			case Oextub: snprintf(e, sizeof e, "((_ zero_extend 56) ((_ extract 7 0) %s))", a0); break;
			case Oextsh: snprintf(e, sizeof e, "((_ sign_extend 48) ((_ extract 15 0) %s))", a0); break;
			case Oextuh: snprintf(e, sizeof e, "((_ zero_extend 48) ((_ extract 15 0) %s))", a0); break;
			case Oextsw: snprintf(e, sizeof e, "((_ sign_extend 32) ((_ extract 31 0) %s))", a0); break;
			case Oextuw: snprintf(e, sizeof e, "((_ zero_extend 32) ((_ extract 31 0) %s))", a0); break;
			case Osel1:
				/* the sel0 just before it holds the condition */
				for (k = i - b->ins; k > 0 && b->ins[k-1].op == Osel1; k--)
					;
				if (k == 0 || b->ins[k-1].op != Osel0
				|| !sref(fn, b->ins[k-1].arg[0], t, sizeof t))
					return 0;
				snprintf(e, sizeof e,
					"(ite (distinct ((_ extract 31 0) %s) (_ bv0 32)) %s %s)", t, a0, a1);
				break;
			default:
				return 0;
			}
		def:
			if (!w && (op == Ocopy || op == Oprov || op == Oadd || op == Osub
			|| op == Oneg || op == Omul || op == Oand || op == Oor
			|| op == Oxor || op == Osel1 || ispar(op))) {
				snprintf(t, sizeof t, "%c_%u_", sp, i->to.val);
				fprintf(sf, "(define-fun %s () (_ BitVec 64) %s)\n", t, e);
				snprintf(e, sizeof e, "((_ zero_extend 32) ((_ extract 31 0) %s))", t);
			}
			fprintf(sf, "(define-fun %c_%u () (_ BitVec 64) %s)\n", sp, i->to.val, e);
		}
		/* the edges out of b */
		switch (b->jmp.type) {
		case Jjmp:
			fprintf(sf, "(define-fun %c_e%u_%u () Bool %c_r%u)\n",
				sp, b->id, b->s1->id, sp, b->id);
			break;
		case Jjnz:
			if (!sref(fn, b->jmp.arg, a0, sizeof a0))
				return 0;
			if (b->s1 == b->s2) {
				fprintf(sf, "(define-fun %c_e%u_%u () Bool %c_r%u)\n",
					sp, b->id, b->s1->id, sp, b->id);
				break;
			}
			fprintf(sf, "(define-fun %c_e%u_%u () Bool (and %c_r%u (distinct ((_ extract 31 0) %s) (_ bv0 32))))\n",
				sp, b->id, b->s1->id, sp, b->id, a0);
			fprintf(sf, "(define-fun %c_e%u_%u () Bool (and %c_r%u (= ((_ extract 31 0) %s) (_ bv0 32))))\n",
				sp, b->id, b->s2->id, sp, b->id, a0);
			break;
		}
	}
	/* the result: the value of the return block reached */
	fprintf(sf, "(define-fun %c_res () (_ BitVec 64)", sp);
	n = 0;
	for (b = fn->start; b; b = b->link) {
		if (b->jmp.type != Jretw && b->jmp.type != Jretl && b->jmp.type != Jret0)
			continue;
		if (b->jmp.type == Jret0)
			snprintf(a0, sizeof a0, "(_ bv0 64)");
		else if (!sref(fn, b->jmp.arg, a0, sizeof a0))
			return 0;
		if (b->jmp.type == Jretw)
			fprintf(sf, " (ite %c_r%u ((_ zero_extend 32) ((_ extract 31 0) %s))", sp, b->id, a0);
		else
			fprintf(sf, " (ite %c_r%u %s", sp, b->id, a0);
		n++;
	}
	fprintf(sf, " (_ bv0 64)");
	for (k = 0; k < n; k++)
		fputc(')', sf);
	fprintf(sf, ")\n");
	return n > 0;
}

void
tv_smt(char *pass, Fn *before, Fn *after, int expect_sat)
{
	static char *dir;
	static int init;
	char path[4096], *s;
	uint k, npar;
	Ins *i;

	if (!init) {
		dir = getenv("SIGIL_TV_SMT");
		init = 1;
	}
	if (!dir || !*dir || !smtable(before) || !smtable(after))
		return;
	snprintf(path, sizeof path, "%s/%s.%s.smt2", dir, before->name, pass);
	for (s = path + strlen(dir) + 1; *s; s++)
		if (*s == '/')
			*s = '_';
	sf = fopen(path, "w");
	if (!sf)
		return;
	fprintf(sf, "; expect %s\n; %s, pass %s\n(set-logic QF_BV)\n",
		expect_sat ? "sat" : "unsat", before->name, pass);
	npar = 0;
	for (i = before->start->ins; i < &before->start->ins[before->start->nins]; i++)
		npar += ispar(i->op);
	for (k = 0; k < npar; k++)
		fprintf(sf, "(declare-const p%u (_ BitVec 64))\n", k);
	sp = 'a';
	if (!swrite(before))
		goto drop;
	sp = 'b';
	if (!swrite(after))
		goto drop;
	fprintf(sf, "(assert (distinct a_res b_res))\n(check-sat)\n");
	fclose(sf);
	return;
drop:
	fclose(sf);
	remove(path);
}
