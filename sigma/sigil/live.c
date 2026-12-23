#include "all.h"

void
liveon(BSet *v, Blk *b, Blk *s)
{
	Phi *p;
	uint a;

	bscopy(v, s->in);
	for (p=s->phi; p; p=p->link)
		if (rtype(p->to) == RTmp)
			bsclr(v, p->to.val);
	for (p=s->phi; p; p=p->link)
		for (a=0; a<p->narg; a++)
			if (p->blk[a] == b)
			if (rtype(p->arg[a]) == RTmp) {
				bsset(v, p->arg[a].val);
				bsset(b->gen, p->arg[a].val);
			}
}

static void
bset(Ref r, Blk *b, int *nlv, Tmp *tmp)
{

	if (rtype(r) != RTmp)
		return;
	bsset(b->gen, r.val);
	if (!bshas(b->in, r.val)) {
		nlv[KBASE(tmp[r.val].cls)]++;
		bsset(b->in, r.val);
	}
}

/* The blocks' in, out and gen sets, all in one buffer that later calls
 * reuse (ssa's call, then the one after isel with more temps): the pool
 * frees nothing before the function is done, and a fresh set per block
 * every call was sigil's peak memory. The buffer only grows, by a
 * quarter more than asked, and is kept for the next functions. */
static bits *lbuf;
static size_t lcap;

static void
livesets(Fn *f)
{
	Blk *b;
	size_t w, need, k;

	w = (f->ntmp + NBit-1) / NBit;
	need = 0;
	for (b=f->start; b; b=b->link)
		need += 3 * w;
	if (need > lcap) {
		free(lbuf);
		lcap = need + need / 4;
		lbuf = emalloc(lcap * sizeof lbuf[0]);
	} else
		memset(lbuf, 0, need * sizeof lbuf[0]);
	k = 0;
	for (b=f->start; b; b=b->link) {
		b->in->t = lbuf + k;
		b->out->t = lbuf + k + w;
		b->gen->t = lbuf + k + 2 * w;
		b->in->nt = b->out->nt = b->gen->nt = w;
		k += 3 * w;
	}
}

/* liveness analysis
 * requires rpo computation
 */
void
filllive(Fn *f)
{
	Blk *b;
	Ins *i;
	int k, t, m[2], n, chg, nlv[2];
	BSet u[1], v[1];
	Mem *ma;

	bsinit(u, f->ntmp);
	bsinit(v, f->ntmp);
	livesets(f);
	chg = 1;
Again:
	for (n=f->nblk-1; n>=0; n--) {
		b = f->rpo[n];

		bscopy(u, b->out);
		if (b->s1) {
			liveon(v, b, b->s1);
			bsunion(b->out, v);
		}
		if (b->s2) {
			liveon(v, b, b->s2);
			bsunion(b->out, v);
		}
		for (k=0; k<b->nsw; k++) {
			liveon(v, b, b->sw[k]);
			bsunion(b->out, v);
		}
		chg |= !bsequal(b->out, u);

		memset(nlv, 0, sizeof nlv);
		b->out->t[0] |= T.rglob;
		bscopy(b->in, b->out);
		for (t=0; bsiter(b->in, &t); t++)
			nlv[KBASE(f->tmp[t].cls)]++;
		if (rtype(b->jmp.arg) == RCall) {
			assert((int)bscount(b->in) == T.nrglob &&
				b->in->t[0] == T.rglob);
			b->in->t[0] |= T.retregs(b->jmp.arg, nlv);
		} else
			bset(b->jmp.arg, b, nlv, f->tmp);
		for (k=0; k<2; k++)
			b->nlive[k] = nlv[k];
		for (i=&b->ins[b->nins]; i!=b->ins;) {
			if ((--i, i->op == Ocall || i->op == Osyscall)
			&& rtype(i->arg[1]) == RCall) {
				b->in->t[0] &= ~T.retregs(i->arg[1], m);
				for (k=0; k<2; k++) {
					nlv[k] -= m[k];
					/* caller-save registers are used
					 * by the callee, in that sense,
					 * right in the middle of the call,
					 * they are live: */
					nlv[k] += T.nrsave[k];
					if (nlv[k] > b->nlive[k])
						b->nlive[k] = nlv[k];
				}
				b->in->t[0] |= T.argregs(i->arg[1], m);
				for (k=0; k<2; k++) {
					nlv[k] -= T.nrsave[k];
					nlv[k] += m[k];
				}
			}
			if (!req(i->to, R)) {
				assert(rtype(i->to) == RTmp);
				t = i->to.val;
				if (bshas(b->in, t))
					nlv[KBASE(f->tmp[t].cls)]--;
				bsset(b->gen, t);
				bsclr(b->in, t);
			}
			for (k=0; k<2; k++)
				switch (rtype(i->arg[k])) {
				case RMem:
					ma = &f->mem[i->arg[k].val];
					bset(ma->base, b, nlv, f->tmp);
					bset(ma->index, b, nlv, f->tmp);
					break;
				default:
					bset(i->arg[k], b, nlv, f->tmp);
					break;
				}
			for (k=0; k<2; k++)
				if (nlv[k] > b->nlive[k])
					b->nlive[k] = nlv[k];
		}
	}
	if (chg) {
		chg = 0;
		goto Again;
	}

	if (debug['L']) {
		fprintf(stderr, "\n> Liveness analysis:\n");
		for (b=f->start; b; b=b->link) {
			fprintf(stderr, "\t%-10sin:   ", b->name);
			dumpts(b->in, f->tmp, stderr);
			fprintf(stderr, "\t          out:  ");
			dumpts(b->out, f->tmp, stderr);
			fprintf(stderr, "\t          gen:  ");
			dumpts(b->gen, f->tmp, stderr);
			fprintf(stderr, "\t          live: ");
			fprintf(stderr, "%d %d\n", b->nlive[0], b->nlive[1]);
		}
	}
}

/* t is live into b: into its predecessors' ends too, up to its definitions
 * (gen here: the blocks that define it) */
static void
livein(Blk *b, int t, Blk **wl)
{
	Blk *p;
	uint k, n;

	if (bshas(b->in, t))
		return;
	bsset(b->in, t);
	n = 0;
	wl[n++] = b;
	while (n) {
		b = wl[--n];
		for (k=0; k<b->npred; k++) {
			p = b->pred[k];
			bsset(p->out, t);
			if (!bshas(p->gen, t) && !bshas(p->in, t)) {
				bsset(p->in, t);
				wl[n++] = p;
			}
		}
	}
}

/* in and out for the temporaries marked unssa alone, for ssa() again: from
 * each use not after a definition in its block, back to the definitions.
 * Requires the predecessors */
void
livesome(Fn *f)
{
	Blk *b, **wl;
	Phi *p;
	Ins *i;
	uint k;
	int m, t;

	livesets(f);
	for (b=f->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link)
			if (f->tmp[p->to.val].unssa)
				bsset(b->gen, p->to.val);
		for (i=b->ins; i<&b->ins[b->nins]; i++)
			if (rtype(i->to) == RTmp && f->tmp[i->to.val].unssa)
				bsset(b->gen, i->to.val);
	}
	/* a block enters the list once for each temporary */
	wl = emalloc((f->nblk + 1) * sizeof wl[0]);
#define USE(r) \
	if (rtype(r) == RTmp && f->tmp[t = (r).val].unssa \
	&& f->tmp[t].visit != (int)b->id + 1) \
		livein(b, t, wl);
	for (t=0; t<f->ntmp; t++)
		if (f->tmp[t].unssa)
			f->tmp[t].visit = 0;
	for (b=f->start; b; b=b->link) {
		for (p=b->phi; p; p=p->link) {
			if (f->tmp[p->to.val].unssa)
				f->tmp[p->to.val].visit = b->id + 1;
			for (k=0; k<p->narg; k++)
				if (rtype(p->arg[k]) == RTmp
				&& f->tmp[t = p->arg[k].val].unssa) {
					bsset(p->blk[k]->out, t);
					if (!bshas(p->blk[k]->gen, t))
						livein(p->blk[k], t, wl);
				}
		}
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			for (m=0; m<2; m++)
				USE(i->arg[m])
			if (rtype(i->to) == RTmp && f->tmp[i->to.val].unssa)
				f->tmp[i->to.val].visit = b->id + 1;
		}
		USE(b->jmp.arg)
	}
#undef USE
	free(wl);
}
