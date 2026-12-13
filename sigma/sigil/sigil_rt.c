/* Portable low-level operations (book 29.10): each target's exact
 * sequence for `atomic compare_exchange` and `barrier memory`, emitted
 * once per output as small local routines that the sigIL lowering calls.
 * A call is also a compiler-level memory clobber, so no load or store
 * moves across it. */

#include "sigil.h"
#include <string.h>

int sigil_cas_used;     /* bit 0: 32-bit CAS, bit 1: 64-bit CAS */
int sigil_fence_used;

/* label: <prefix><name>: (local, aligned) */
static void
label(FILE *f, const char *name)
{
	fprintf(f, ".text\n.balign 16\n%s%s:\n", T.assym, name);
}

void
sigil_emit_portable(FILE *f)
{
	int amd64 = strncmp(T.name, "amd64", 5) == 0;
	int arm64 = strncmp(T.name, "arm64", 5) == 0;

	if (sigil_fence_used) {
		label(f, "__sigil_fence");
		if (amd64)
			fputs("\tmfence\n\tret\n", f);
		else if (arm64)
			fputs("\tdmb ish\n\tret\n", f);
		else
			fputs("\tfence rw, rw\n\tret\n", f);
	}
	/* old = cas(p, expected, desired): store desired iff *p == expected */
	if (sigil_cas_used & 2) {
		label(f, "__sigil_cas64");
		if (amd64)
			fputs("\tmovq %rsi, %rax\n"
			      "\tlock cmpxchgq %rdx, (%rdi)\n"
			      "\tret\n", f);
		else if (arm64)
			fputs("1:\tldaxr x3, [x0]\n"
			      "\tcmp x3, x1\n"
			      "\tb.ne 2f\n"
			      "\tstlxr w4, x2, [x0]\n"
			      "\tcbnz w4, 1b\n"
			      "\tmov x0, x3\n"
			      "\tret\n"
			      "2:\tclrex\n"
			      "\tmov x0, x3\n"
			      "\tret\n", f);
		else
			fputs("1:\tlr.d.aqrl t0, (a0)\n"
			      "\tbne t0, a1, 2f\n"
			      "\tsc.d.rl t1, a2, (a0)\n"
			      "\tbnez t1, 1b\n"
			      "2:\tmv a0, t0\n"
			      "\tret\n", f);
	}
	if (sigil_cas_used & 1) {
		label(f, "__sigil_cas32");
		if (amd64)
			fputs("\tmovl %esi, %eax\n"
			      "\tlock cmpxchgl %edx, (%rdi)\n"
			      "\tret\n", f);
		else if (arm64)
			fputs("1:\tldaxr w3, [x0]\n"
			      "\tcmp w3, w1\n"
			      "\tb.ne 2f\n"
			      "\tstlxr w4, w2, [x0]\n"
			      "\tcbnz w4, 1b\n"
			      "\tmov w0, w3\n"
			      "\tret\n"
			      "2:\tclrex\n"
			      "\tmov w0, w3\n"
			      "\tret\n", f);
		else
			/* lr.w sign-extends; compare against the sign-extended
			 * low word of the expected value */
			fputs("\taddw a1, a1, zero\n"
			      "1:\tlr.w.aqrl t0, (a0)\n"
			      "\tbne t0, a1, 2f\n"
			      "\tsc.w.rl t1, a2, (a0)\n"
			      "\tbnez t1, 1b\n"
			      "2:\tmv a0, t0\n"
			      "\tret\n", f);
	}
}
