#include "all.h"

/* eliminate sub-word abi op
 * variants for targets that
 * treat char/short/... as
 * words with arbitrary high
 * bits
 */
void
elimsb(Fn *fn)
{
	Blk *b;
	Ins *i;

	for (b=fn->start; b; b=b->link) {
		for (i=b->ins; i<&b->ins[b->nins]; i++) {
			if (isargbh(i->op))
				i->op = Oarg;
			if (isparbh(i->op))
				i->op = Opar;
		}
		if (isretbh(b->jmp.type))
			b->jmp.type = Jretw;
	}
}

/* the abi1 driver shared by all targets: prepend the lowered
 * parameters to the start block, then lower returns, calls,
 * system calls and target-specific ops of every block in a
 * reverse instruction walk, doing the start block last so it
 * can receive the instructions the calls queued */
void
abilower(Fn *fn, AbiHooks *h)
{
	Blk *b;
	Ins *i, *i0;
	Insl *il;
	int n0, n1, ioff;

	for (b=fn->start; b; b=b->link)
		b->visit = 0;

	/* lower parameters */
	for (b=fn->start, i=b->ins; i<&b->ins[b->nins]; i++)
		if (!ispar(i->op))
			break;
	h->selpar(fn, b->ins, i);
	n0 = &insb[NIns] - curi;
	ioff = i - b->ins;
	n1 = b->nins - ioff;
	vgrow(&b->ins, n0+n1);
	icpy(b->ins+n0, b->ins+ioff, n1);
	icpy(b->ins, curi, n0);
	b->nins = n0+n1;
	if (h->parsdone)
		h->parsdone(fn);

	/* lower calls, returns, and the rest */
	il = 0;
	b = fn->start;
	do {
		if (!(b = b->link))
			b = fn->start; /* do it last */
		if (b->visit)
			continue;
		curi = &insb[NIns];
		if (h->blkstart)
			h->blkstart(fn, b);
		h->selret(b, fn);
		for (i=&b->ins[b->nins]; i!=b->ins;)
			switch ((--i)->op) {
			case Ocall:
				for (i0=i; i0>b->ins; i0--)
					if (!isarg((i0-1)->op))
						break;
				h->selcall(fn, i0, i, &il);
				i = i0;
				break;
			case Osyscall:
				for (i0=i; i0>b->ins; i0--)
					if ((i0-1)->op != Osysarg)
						break;
				h->selsys(fn, i0, i);
				i = i0;
				break;
			case Oarg:
			case Oargc:
				die("unreachable");
			default:
				if (!h->selins || !h->selins(fn, b, i))
					emiti(*i);
				break;
			}
		if (b == fn->start)
			for (; il; il=il->link)
				emiti(il->i);
		idup(b, curi, &insb[NIns]-curi);
	} while (b != fn->start);

	if (debug['A']) {
		fprintf(stderr, "\n> After ABI lowering:\n");
		printfn(fn, stderr);
	}
}

/* a syscall group (book 29.10) whose number and up to six
 * arguments all go in registers: syregs[0] takes the number,
 * the rest the arguments, ret is the result register. The CALL
 * ref has bit 13 set (so argregs decodes syregs exactly) and
 * the argument count at bit nshift. spill and rega expect a
 * call-like op to be followed by a copy from the return
 * register, so emit that copy, then the syscall, then the
 * operand copies (all backward). */
void
selsysregs(Ins *i0, Ins *i1, int syregs[7], int ret, int nshift)
{
	int j, nsy;

	nsy = i1 - i0;
	if (nsy < 1 || nsy > 7)
		die("invalid syscall group");
	emit(Ocopy, i1->cls, i1->to, TMP(ret), R);
	emit(Osyscall, 0, R, R, CALL((1 << 13) | ((nsy - 1) << nshift) | 1));
	for (j=nsy-1; j>=0; j--)
		emit(Ocopy, Kl, TMP(syregs[j]), i0[j].arg[0], R);
}
