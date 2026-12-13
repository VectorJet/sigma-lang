#include "all.h"
#include "egraph.h"

/* egrules.c: the e-graph's rule table (egraph.c runs it), the constant
 * folder, and the SMT-LIB obligations written from both (SIGIL_EG_SMT).
 *
 * The rules are a table of s-expressions, read once by the matcher and,
 * with SIGIL_EG_SMT=<dir>, by eg_smt(), which writes one SMT-LIB (QF_BV)
 * obligation per rule and class (w: 32 bits, l: 64) asserting that the two
 * sides differ under the rule's conditions: z3 must answer unsat. So the
 * proof is of the table the pass executes, not of a copy of it. The
 * constant folder (egfold, also used for the constant parts of right-hand
 * sides) is checked against the solver's semantics on sample operands.
 *
 * Pattern language, per class K (w or l):
 *   x y z        any value of class K
 *   c c1 c2 s    a constant of class K
 *   123 -1       that constant (truncated to K)
 *   W MIN MAX    K's width, smallest and largest signed value
 *   (pow2 s)     left side only: a constant 1 << s, binding s
 *   (op a b)     add sub mul div rem udiv urem and or xor sar shr shl,
 *                (neg a); compares ceq cne csge csgt csle cslt cuge cugt
 *                cule cult only at the root (both sides) or in conditions
 * A right side subterm of constants only is folded (egfold) when the rule
 * fires. Conditions are compares over constants. Shift amounts are taken
 * modulo the width (QBE's semantics), divisions have a non-zero constant
 * divisor in every rule (so no rule adds or removes a trap).
 *
 * Switches: SIGIL_EG_OFF=<rule|family>,... turns rules off;
 * SIGIL_EG_MUTATE=<rule> breaks one on purpose (its obligation must
 * come back sat). */

#pragma GCC diagnostic ignored "-Wmissing-field-initializers"

static char *gname[NG] = {
	"add", "sub", "neg", "mul", "div", "rem", "udiv", "urem",
	"and", "or", "xor", "sar", "shr", "shl",
	"smulh", "umulh", "extsw", "extuw", "trunc",
	"ceq", "cne", "csge", "csgt", "csle", "cslt", "cuge", "cugt", "cule", "cult",
	"pow2",
};

static char *gsmt[NG] = {
	"bvadd", "bvsub", "bvneg", "bvmul", "bvsdiv", "bvsrem", "bvudiv", "bvurem",
	"bvand", "bvor", "bvxor", "bvashr", "bvlshr", "bvshl",
	0, 0, 0, 0, 0,  /* smtterm spells them out */
	"=", "distinct", "bvsge", "bvsgt", "bvsle", "bvslt", "bvuge", "bvugt", "bvule", "bvult",
	0,
};

/* g on constants of class k: 1 and *r, or 0 (a division that traps or is
 * by zero). Compares give 0 or 1. The semantics are SMT-LIB's bit-vector
 * ones, which eg_smt checks on samples. */
int
eg_fold(int g, int k, uint64_t a, uint64_t b, uint64_t *r)
{
	int w;
	uint64_t mn, m;
	int64_t sa, sb;

	w = k == Kl ? 64 : 32;
	a = trunc_k(a, k);
	b = trunc_k(b, k);
	sa = sext_k(a, k);
	sb = sext_k(b, k);
	mn = k == Kl ? 1ull << 63 : 0x80000000ull;
	m = b & (w - 1);
	switch (g) {
	case Gadd: *r = a + b; break;
	case Gsub: *r = a - b; break;
	case Gneg: *r = -a; break;
	case Gmul: *r = a * b; break;
	case Gdiv:
	case Grem:
		if (b == 0 || (a == mn && sb == -1))
			return 0;
		*r = g == Gdiv ? (uint64_t)(sa / sb) : (uint64_t)(sa % sb);
		break;
	case Gudiv:
	case Gurem:
		if (b == 0)
			return 0;
		*r = g == Gudiv ? a / b : a % b;
		break;
	case Gand: *r = a & b; break;
	case Gor: *r = a | b; break;
	case Gxor: *r = a ^ b; break;
	case Gshl: *r = a << m; break;
	case Gshr: *r = a >> m; break;
	case Gsar: *r = (uint64_t)(sa >> m); break;
	case Gsmulh:
		if (k != Kl)
			return 0;
		*r = (uint64_t)((__extension__ (__int128)sa * sb) >> 64);
		break;
	case Gumulh:
		if (k != Kl)
			return 0;
		*r = (uint64_t)((__extension__ (unsigned __int128)a * b) >> 64);
		break;
	case Gextsw: *r = (uint64_t)(int64_t)(int32_t)a; break;
	case Gextuw: *r = (uint32_t)a; break;
	case Gtrunc: *r = (uint32_t)a; break;
	case Gceq: *r = a == b; return 1;
	case Gcne: *r = a != b; return 1;
	case Gcsge: *r = sa >= sb; return 1;
	case Gcsgt: *r = sa > sb; return 1;
	case Gcsle: *r = sa <= sb; return 1;
	case Gcslt: *r = sa < sb; return 1;
	case Gcuge: *r = a >= b; return 1;
	case Gcugt: *r = a > b; return 1;
	case Gcule: *r = a <= b; return 1;
	case Gcult: *r = a < b; return 1;
	default: return 0;
	}
	*r = trunc_k(*r, k);
	return 1;
}

/* ---- the rule table ---------------------------------------------------- */

ERule eg_rules[] = {
	/* commutative operations, flipped compares */
	{"comm", "add-comm", "(add x y)", "(add y x)"},
	{"comm", "mul-comm", "(mul x y)", "(mul y x)"},
	{"comm", "and-comm", "(and x y)", "(and y x)"},
	{"comm", "or-comm", "(or x y)", "(or y x)"},
	{"comm", "xor-comm", "(xor x y)", "(xor y x)"},
	{"comm", "ceq-comm", "(ceq x y)", "(ceq y x)"},
	{"comm", "cne-comm", "(cne x y)", "(cne y x)"},
	{"comm", "smulh-comm", "(smulh x y)", "(smulh y x)", {0}, "l"},
	{"comm", "umulh-comm", "(umulh x y)", "(umulh y x)", {0}, "l"},
	{"flip", "cslt-flip", "(cslt x y)", "(csgt y x)"},
	{"flip", "csgt-flip", "(csgt x y)", "(cslt y x)"},
	{"flip", "csle-flip", "(csle x y)", "(csge y x)"},
	{"flip", "csge-flip", "(csge x y)", "(csle y x)"},
	{"flip", "cult-flip", "(cult x y)", "(cugt y x)"},
	{"flip", "cugt-flip", "(cugt x y)", "(cult y x)"},
	{"flip", "cule-flip", "(cule x y)", "(cuge y x)"},
	{"flip", "cuge-flip", "(cuge x y)", "(cule y x)"},
	/* identities and absorbing values */
	{"ident", "add-0", "(add x 0)", "x"},
	{"ident", "sub-0", "(sub x 0)", "x"},
	{"ident", "mul-1", "(mul x 1)", "x"},
	{"ident", "div-1", "(div x 1)", "x"},
	{"ident", "udiv-1", "(udiv x 1)", "x"},
	{"ident", "or-0", "(or x 0)", "x"},
	{"ident", "xor-0", "(xor x 0)", "x"},
	{"ident", "and-m1", "(and x -1)", "x"},
	{"ident", "shl-0", "(shl x 0)", "x"},
	{"ident", "shr-0", "(shr x 0)", "x"},
	{"ident", "sar-0", "(sar x 0)", "x"},
	{"zero", "mul-0", "(mul x 0)", "0"},
	{"zero", "and-0", "(and x 0)", "0"},
	{"zero", "or-m1", "(or x -1)", "-1"},
	{"zero", "rem-1", "(rem x 1)", "0"},
	{"zero", "urem-1", "(urem x 1)", "0"},
	/* an operation of a value with itself */
	{"same", "sub-same", "(sub x x)", "0"},
	{"same", "xor-same", "(xor x x)", "0"},
	{"same", "and-same", "(and x x)", "x"},
	{"same", "or-same", "(or x x)", "x"},
	{"same", "ceq-same", "(ceq x x)", "1"},
	{"same", "cne-same", "(cne x x)", "0"},
	{"same", "csle-same", "(csle x x)", "1"},
	{"same", "cslt-same", "(cslt x x)", "0"},
	{"same", "cule-same", "(cule x x)", "1"},
	{"same", "cult-same", "(cult x x)", "0"},
	/* negation, inverse pairs */
	{"neg", "neg-neg", "(neg (neg x))", "x"},
	{"neg", "sub-0x", "(sub 0 x)", "(neg x)"},
	{"neg", "mul-m1", "(mul x -1)", "(neg x)"},
	{"neg", "add-neg", "(add x (neg y))", "(sub x y)"},
	{"neg", "sub-neg", "(sub x (neg y))", "(add x y)"},
	{"neg", "neg-sub", "(neg (sub x y))", "(sub y x)"},
	{"cancel", "add-sub", "(add (sub x y) y)", "x"},
	{"cancel", "sub-add", "(sub (add x y) y)", "x"},
	{"cancel", "sub-add2", "(sub (add x y) x)", "y"},
	{"cancel", "sub-sub", "(sub x (sub x y))", "y"},
	{"cancel", "xor-xor", "(xor (xor x y) y)", "x"},
	/* reassociation (QBE integers wrap: exact for + * & | ^) */
	{"reassoc", "add-add-c", "(add (add x c1) c2)", "(add x (add c1 c2))"},
	{"reassoc", "sub-add-c", "(sub (add x c1) c2)", "(add x (sub c1 c2))"},
	{"reassoc", "add-sub-c", "(add (sub x c1) c2)", "(add x (sub c2 c1))"},
	{"reassoc", "sub-sub-c", "(sub (sub x c1) c2)", "(sub x (add c1 c2))"},
	{"reassoc", "csub-c", "(sub c1 (sub c2 x))", "(add x (sub c1 c2))"},
	{"reassoc", "mul-mul-c", "(mul (mul x c1) c2)", "(mul x (mul c1 c2))"},
	{"reassoc", "and-and-c", "(and (and x c1) c2)", "(and x (and c1 c2))"},
	{"reassoc", "or-or-c", "(or (or x c1) c2)", "(or x (or c1 c2))"},
	{"reassoc", "xor-xor-c", "(xor (xor x c1) c2)", "(xor x (xor c1 c2))"},
	{"reassoc", "add-c-out", "(add (add x c) y)", "(add (add x y) c)"},
	{"reassoc", "sub-c-out", "(sub (add x c) y)", "(add (sub x y) c)"},
	{"reassoc", "add-sub-out", "(add (sub x y) z)", "(sub (add x z) y)"},
	{"reassoc", "add-assoc", "(add (add x y) z)", "(add x (add y z))"},
	{"reassoc", "shl-shl", "(shl (shl x c1) c2)", "(shl x (add c1 c2))",
		{"(cult c1 W)", "(cult c2 W)", "(cult (add c1 c2) W)"}},
	/* two symbolic right shifts: ~9 s for z3, ~5 s with c1 enumerated
	 * (shl-shl is 50 ms symbolic, 1 s enumerated) */
	{"reassoc", "shr-shr", "(shr (shr x c1) c2)", "(shr x (add c1 c2))",
		{"(cult c1 W)", "(cult c2 W)", "(cult (add c1 c2) W)"}, 0, "c1"},
	{"reassoc", "sar-sar", "(sar (sar x c1) c2)", "(sar x (add c1 c2))",
		{"(cult c1 W)", "(cult c2 W)", "(cult (add c1 c2) W)"}, 0, "c1"},
	/* chains past the width (combine's shiftchain did these by hand) */
	{"reassoc", "shl-shl-out", "(shl (shl x c1) c2)", "0",
		{"(cult c1 W)", "(cult c2 W)", "(cuge (add c1 c2) W)"}},
	{"reassoc", "shr-shr-out", "(shr (shr x c1) c2)", "0",
		{"(cult c1 W)", "(cult c2 W)", "(cuge (add c1 c2) W)"}},
	{"reassoc", "sar-sar-out", "(sar (sar x c1) c2)", "(sar x (sub W 1))",
		{"(cult c1 W)", "(cult c2 W)", "(cuge (add c1 c2) W)"}},
	/* strength: multiplications, distribution, unsigned divisions */
	{"strength", "add-self", "(add x x)", "(shl x 1)"},
	{"strength", "mul-pow2", "(mul x (pow2 s))", "(shl x s)"},
	/* shifts of one value combined: a multiply (only then, so that not
	 * every shift brings a mul node into its class) */
	{"strength", "shl-add-shl", "(add (shl x c1) (shl x c2))",
		"(mul x (add (shl 1 c1) (shl 1 c2)))", {"(cult c1 W)", "(cult c2 W)"}},
	{"strength", "shl-sub-shl", "(sub (shl x c1) (shl x c2))",
		"(mul x (sub (shl 1 c1) (shl 1 c2)))", {"(cult c1 W)", "(cult c2 W)"}},
	{"strength", "shl-add-x", "(add (shl x c) x)", "(mul x (add (shl 1 c) 1))",
		{"(cult c W)"}},
	{"strength", "shl-sub-x", "(sub (shl x c) x)", "(mul x (sub (shl 1 c) 1))",
		{"(cult c W)"}},
	{"strength", "mul-add-shl", "(add (mul x c1) (shl x c2))",
		"(mul x (add c1 (shl 1 c2)))", {"(cult c2 W)"}},
	{"strength", "mul-add-x", "(add (mul x c) x)", "(mul x (add c 1))"},
	{"strength", "mul-sub-x", "(sub (mul x c) x)", "(mul x (sub c 1))"},
	{"strength", "mul-add-mul", "(add (mul x c1) (mul x c2))", "(mul x (add c1 c2))"},
	{"strength", "mul-sub-mul", "(sub (mul x c1) (mul x c2))", "(mul x (sub c1 c2))"},
	{"strength", "mul-distrib", "(mul (add x c1) c2)", "(add (mul x c2) (mul c1 c2))"},
	{"strength", "udiv-pow2", "(udiv x (pow2 s))", "(shr x s)"},
	{"strength", "urem-pow2", "(urem x (pow2 s))", "(and x (sub (shl 1 s) 1))"},
	{"strength", "shr-shl-mask", "(shl (shr x c) c)", "(and x (shl -1 c))", {"(cult c W)"}},
	/* compares against constants */
	{"cmp", "ceq-add-c", "(ceq (add x c1) c2)", "(ceq x (sub c2 c1))"},
	{"cmp", "cne-add-c", "(cne (add x c1) c2)", "(cne x (sub c2 c1))"},
	{"cmp", "ceq-sub-c", "(ceq (sub x c1) c2)", "(ceq x (add c2 c1))"},
	{"cmp", "cne-sub-c", "(cne (sub x c1) c2)", "(cne x (add c2 c1))"},
	{"cmp", "ceq-xor-c", "(ceq (xor x c1) c2)", "(ceq x (xor c1 c2))"},
	{"cmp", "cne-xor-c", "(cne (xor x c1) c2)", "(cne x (xor c1 c2))"},
	{"cmp", "ceq-sub-0", "(ceq (sub x y) 0)", "(ceq x y)"},
	{"cmp", "cne-sub-0", "(cne (sub x y) 0)", "(cne x y)"},
	{"cmp", "ceq-neg-0", "(ceq (neg x) 0)", "(ceq x 0)"},
	{"cmp", "cult-1", "(cult x 1)", "(ceq x 0)"},
	{"cmp", "cuge-1", "(cuge x 1)", "(cne x 0)"},
	{"cmp", "cslt-min", "(cslt x MIN)", "0"},
	{"cmp", "cult-0", "(cult x 0)", "0"},
	/* overflow tests (sigma's checked arithmetic, as combine() matches
	 * them by hand): r = x + c overflows exactly when x is past MAX - c
	 * (or MIN - c), r = x - c when x is past MIN + c (MAX + c) */
	{"ovf", "ovf-add-pos",
		"(cslt (and (xor x (add x c)) (xor c (add x c))) 0)",
		"(csgt x (sub MAX c))", {"(csgt c 0)"}},
	{"ovf", "ovf-add-neg",
		"(cslt (and (xor x (add x c)) (xor c (add x c))) 0)",
		"(cslt x (sub MIN c))", {"(cslt c 0)"}},
	{"ovf", "ovf-add-0",
		"(cslt (and (xor x (add x 0)) (xor 0 (add x 0))) 0)", "0"},
	{"ovf", "ovf-sub-pos",
		"(cslt (and (xor x c) (xor x (sub x c))) 0)",
		"(cslt x (add MIN c))", {"(csgt c 0)"}},
	{"ovf", "ovf-sub-neg",
		"(cslt (and (xor x c) (xor x (sub x c))) 0)",
		"(csgt x (add MAX c))", {"(cslt c 0)"}},
	{"ovf", "ovf-neg",
		"(cslt (and (xor 0 x) (xor 0 (sub 0 x))) 0)", "(ceq x MIN)"},
	{"ovf", "ovf-uadd", "(cult (add x c) x)", "(cugt x (sub -1 c))"},
	{"ovf", "ovf-uadd2", "(cult (add x c) c)", "(cugt x (sub -1 c))"},
	/* multiply overflow tests (combine0's chkmul, by hand until now):
	 * x * c overflows exactly when x is outside [lo, hi], lo and hi the
	 * quotients of the class's bounds by c. 64 bits: the front end's
	 * smulh(x, c) != sar(x * c, 63), umulh(x, c) != 0. Family mulh (the
	 * 64-bit tests and the signed 32-bit ranges: two wide constants) is
	 * off where the target multiplies wide natively (mulhoff()); mulo (c
	 * of -1, and the unsigned 32-bit bound: one w constant) runs anywhere.
	 * c of 0 and 1 needs no rule of its own: x * c collapses to 0 or x
	 * when the seed is made, and the identities below fold the test to
	 * a compare of equal values. Proven one c at a time (enumc): a
	 * symbolic product of two symbolic words is too slow. */
	{"mulo", "smulh-0", "(smulh x 0)", "0", {0}, "l"},
	{"mulo", "umulh-0", "(umulh x 0)", "0", {0}, "l"},
	{"mulo", "smulh-1", "(smulh x 1)", "(sar x 63)", {0}, "l"},
	{"mulo", "umulh-1", "(umulh x 1)", "0", {0}, "l"},
	{"mulo", "trunc-extsw", "(trunc (extsw x))", "x", {0}, "w"},
	{"mulo", "trunc-extuw", "(trunc (extuw x))", "x", {0}, "w"},
	{"mulh", "mulo-s-pos", "(cne (smulh x c) (sar (mul x c) 63))",
		"(cugt (sub x (div MIN c)) (sub (div MAX c) (div MIN c)))",
		{"(csgt c 1)"}, "l"},
	{"mulh", "mulo-s-neg", "(cne (smulh x c) (sar (mul x c) 63))",
		"(cugt (sub x (div MAX c)) (sub (div MIN c) (div MAX c)))",
		{"(cslt c -1)"}, "l"},
	{"mulo", "mulo-s-m1", "(cne (smulh x -1) (sar (mul x -1) 63))",
		"(ceq x MIN)", {0}, "l"},
	{"mulh", "mulo-u", "(cne (umulh x c) 0)", "(cugt x (udiv -1 c))",
		{"(cugt c 1)"}, "l"},
	/* 32 bits: m = ext(x) * c, an l product, overflows the word when
	 * m != ext(low word of m); c a word constant (the front end's), so
	 * the l product is exact. The test is a w subtract, zero-extended
	 * (free: a w write clears the upper half) and compared at l. */
	{"mulh", "mulo-sw-pos",
		"(cne (mul (extsw x) c) (extsw (trunc (mul (extsw x) c))))",
		"(cugt (extuw (sub x (div -2147483648 c))) "
		"(sub (div 2147483647 c) (div -2147483648 c)))",
		{"(csgt c 1)", "(csle c 2147483647)"}, "l"},
	{"mulh", "mulo-sw-neg",
		"(cne (mul (extsw x) c) (extsw (trunc (mul (extsw x) c))))",
		"(cugt (extuw (sub x (div 2147483647 c))) "
		"(sub (div -2147483648 c) (div 2147483647 c)))",
		{"(cslt c -1)", "(csge c -2147483648)"}, "l"},
	{"mulo", "mulo-sw-m1",
		"(cne (mul (extsw x) -1) (extsw (trunc (mul (extsw x) -1))))",
		"(ceq (extuw x) 2147483648)", {0}, "l"},
	{"mulo", "mulo-uw",
		"(cne (mul (extuw x) c) (extuw (trunc (mul (extuw x) c))))",
		"(cugt (extuw x) (udiv 4294967295 c))",
		{"(cugt c 1)", "(cule c 4294967295)"}, "l"},
};

int eg_nrules = sizeof eg_rules / sizeof eg_rules[0];
CRule eg_crules[EgNRules];
static int rinit;

static int
varnum(CRule *r, char *s, int n, int con)
{
	int v;

	for (v = 0; v < r->nvar; v++)
		if (strlen(r->var[v]) == (size_t)n && strncmp(r->var[v], s, n) == 0)
			return v;
	if (r->nvar == NVar)
		die("egraph: too many variables in a rule");
	r->var[v] = emalloc(n + 1);
	memcpy(r->var[v], s, n);
	r->iscon[v] = con;
	r->nvar++;
	return v;
}

static Pat *
pparse(CRule *r, char **ps, char *rname)
{
	Pat *p;
	char *s, *t;
	int n, g;

	s = *ps;
	while (*s == ' ')
		s++;
	p = emalloc(sizeof *p);
	if (*s == '(') {
		s++;
		for (t = s; *t && *t != ' ' && *t != ')'; t++)
			;
		n = t - s;
		for (g = 0; g < NG; g++)
			if (strlen(gname[g]) == (size_t)n && strncmp(gname[g], s, n) == 0)
				break;
		if (g == NG)
			die("egraph: rule %s: unknown operation %.*s", rname, n, s);
		p->kind = POp;
		p->g = g;
		s = t;
		p->a = pparse(r, &s, rname);
		if (!gunary(g))
			p->b = pparse(r, &s, rname);
		while (*s == ' ')
			s++;
		if (*s != ')')
			die("egraph: rule %s: ) expected", rname);
		*ps = s + 1;
		return p;
	}
	for (t = s; *t && *t != ' ' && *t != ')'; t++)
		;
	n = t - s;
	*ps = t;
	if ((*s >= '0' && *s <= '9') || *s == '-') {
		p->kind = PLit;
		p->lit = strtoll(s, 0, 10);
	} else if (n == 1 && *s == 'W') {
		p->kind = PLit;
		p->sym = 'W';
	} else if (n == 3 && strncmp(s, "MIN", 3) == 0) {
		p->kind = PLit;
		p->sym = 'N';
	} else if (n == 3 && strncmp(s, "MAX", 3) == 0) {
		p->kind = PLit;
		p->sym = 'X';
	} else {
		p->kind = *s == 'c' || *s == 's' ? PCon : PVar;
		p->v = varnum(r, s, n, p->kind == PCon);
	}
	return p;
}

/* only constants (and constant variables) below p */
int
eg_pconst(Pat *p)
{
	if (p->kind == PVar)
		return 0;
	if (p->kind != POp)
		return 1;
	return eg_pconst(p->a) && (!p->b || eg_pconst(p->b));
}

/* compares at the root only; pow2 on the left only */
static void
pcheck(Pat *p, int root, int lhs, char *rname)
{
	if (p->kind != POp)
		return;
	if (GCMP(p->g) && !root)
		die("egraph: rule %s: a compare below the root", rname);
	if (p->g == Gpow2 && (!lhs || p->a->kind != PCon))
		die("egraph: rule %s: (pow2 s) is for left sides", rname);
	pcheck(p->a, 0, lhs, rname);
	if (p->b)
		pcheck(p->b, 0, lhs, rname);
}

static int
listed(char *list, char *name)
{
	char *s;
	size_t n;

	if (!list)
		return 0;
	n = strlen(name);
	for (s = list; *s;) {
		if (strncmp(s, name, n) == 0 && (s[n] == ',' || s[n] == 0))
			return 1;
		s = strchr(s, ',');
		if (!s)
			break;
		s++;
	}
	return 0;
}

/* a broken rule (SIGIL_EG_MUTATE): a compare inverted at the root, or
 * one more than the right side */
static Pat *
pmutate(Pat *p)
{
	Pat *m, *one;

	if (p->kind == POp && GCMP(p->g)) {
		static const int inv[] = {
			[Gceq] = Gcne, [Gcne] = Gceq, [Gcsge] = Gcslt, [Gcsgt] = Gcsle,
			[Gcsle] = Gcsgt, [Gcslt] = Gcsge, [Gcuge] = Gcult,
			[Gcugt] = Gcule, [Gcule] = Gcugt, [Gcult] = Gcuge,
		};
		m = emalloc(sizeof *m);
		*m = *p;
		m->g = inv[p->g];
		return m;
	}
	m = emalloc(sizeof *m);
	one = emalloc(sizeof *one);
	one->kind = PLit;
	one->lit = 1;
	m->kind = POp;
	m->g = Gadd;
	m->a = p;
	m->b = one;
	return m;
}

/* the classes of p's variables: k is -1 (the rule's) until an extension
 * or a truncation fixes it */
static void
pclass(CRule *r, Pat *p, int k, char *rname)
{
	int ka;

	switch (p->kind) {
	case PVar:
	case PCon:
		if (r->vk[p->v] == -2)
			r->vk[p->v] = k;
		/* a constant may be read as its low word (smtterm) */
		else if (r->vk[p->v] != k && !(p->kind == PCon && k == Kw))
			die("egraph: rule %s: %s used at two classes", rname,
				r->var[p->v]);
		return;
	case PLit:
		return;
	}
	ka = k;
	if (p->g == Gextsw || p->g == Gextuw)
		ka = Kw;
	else if (p->g == Gtrunc)
		ka = Kl;
	pclass(r, p->a, ka, rname);
	if (p->b)
		pclass(r, p->b, k, rname);
}

/* is there an operation of the l/w products or extensions below p? */
static int
pwide(Pat *p)
{
	if (p->kind != POp)
		return 0;
	if (p->g == Gsmulh || p->g == Gumulh || p->g == Gextsw
	|| p->g == Gextuw || p->g == Gtrunc)
		return 1;
	return pwide(p->a) || (p->b && pwide(p->b));
}

void
eg_rules_init(void)
{
	CRule *r;
	char *s, *off, *mu;
	int n, c;

	if (rinit)
		return;
	rinit = 1;
	if (eg_nrules > EgNRules)
		die("egraph: more than EgNRules rules");
	off = getenv("SIGIL_EG_OFF");
	mu = getenv("SIGIL_EG_MUTATE");
	for (n = 0; n < eg_nrules; n++) {
		r = &eg_crules[n];
		s = eg_rules[n].lhs;
		r->lhs = pparse(r, &s, eg_rules[n].name);
		pcheck(r->lhs, 1, 1, eg_rules[n].name);
		if (r->lhs->kind != POp)
			die("egraph: rule %s: the left side is no operation", eg_rules[n].name);
		s = eg_rules[n].rhs;
		r->rhs = pparse(r, &s, eg_rules[n].name);
		pcheck(r->rhs, 1, 0, eg_rules[n].name);
		for (c = 0; c < 3 && eg_rules[n].cond[c]; c++) {
			s = eg_rules[n].cond[c];
			r->cond[c] = pparse(r, &s, eg_rules[n].name);
			if (r->cond[c]->kind != POp || !GCMP(r->cond[c]->g)
			|| !eg_pconst(r->cond[c]))
				die("egraph: rule %s: a condition is a compare of constants",
					eg_rules[n].name);
		}
		r->only = -1;
		if (eg_rules[n].only)
			r->only = eg_rules[n].only[0] == 'l' ? Kl : Kw;
		for (c = 0; c < NVar; c++)
			r->vk[c] = -2;
		pclass(r, r->lhs, r->only, eg_rules[n].name);
		pclass(r, r->rhs, r->only, eg_rules[n].name);
		for (c = 0; c < 3 && r->cond[c]; c++)
			pclass(r, r->cond[c], r->only, eg_rules[n].name);
		r->enumc = -1;
		if (pwide(r->lhs))
			for (c = 0; c < r->nvar; c++)
				if (r->iscon[c] && strcmp(r->var[c], "c") == 0)
					r->enumc = c;
		r->enumw = -1;
		if (eg_rules[n].smtenum)
			for (c = 0; c < r->nvar; c++)
				if (r->iscon[c] && strcmp(r->var[c], eg_rules[n].smtenum) == 0)
					r->enumw = c;
		if (eg_rules[n].smtenum && r->enumw < 0)
			die("egraph: rule %s: smtenum %s is not a constant of the rule",
				eg_rules[n].name, eg_rules[n].smtenum);
		r->off = listed(off, "all") || listed(off, eg_rules[n].fam)
			|| listed(off, eg_rules[n].name);
		/* the matcher applies these itself (gcomm): proven, not run */
		if (strcmp(eg_rules[n].fam, "comm") == 0)
			r->off = 1;
		if (listed(mu, eg_rules[n].name)) {
			r->mutant = 1;
			r->rhs = pmutate(r->rhs);
		}
	}
}

/* ---- SMT-LIB obligations ----------------------------------------------- */

static void
smtk(FILE *f, uint64_t v, int k)
{
	fprintf(f, "(_ bv%llu %d)", (unsigned long long)trunc_k(v, k), k == Kl ? 64 : 32);
}

/* p of class k in a rule run at class rk */
static void
smtterm(FILE *f, CRule *r, Pat *p, int k, int rk)
{
	int w;

	w = k == Kl ? 64 : 32;
	switch (p->kind) {
	case PVar:
	case PCon:
		/* a constant of the rule's class l read at w: its low word */
		if (k == Kw && (r->vk[p->v] == Kl || (r->vk[p->v] == -1 && rk == Kl)))
			fprintf(f, "((_ extract 31 0) %s)", r->var[p->v]);
		else
			fprintf(f, "%s", r->var[p->v]);
		return;
	case PLit:
		smtk(f, plit(p, rk, k), k);
		return;
	}
	switch (p->g) {
	case Gpow2:
		fprintf(f, "(bvshl (_ bv1 %d) %s)", w, r->var[p->a->v]);
		return;
	case Gshl:
	case Gshr:
	case Gsar:
		/* QBE: the amount modulo the width */
		fprintf(f, "(%s ", gsmt[p->g]);
		smtterm(f, r, p->a, k, rk);
		fprintf(f, " (bvand ");
		smtterm(f, r, p->b, k, rk);
		fprintf(f, " (_ bv%d %d)))", w - 1, w);
		return;
	case Gsmulh:
	case Gumulh:
		/* the high word of the double-width product */
		fprintf(f, "((_ extract %d %d) (bvmul ((_ %s %d) ", 2 * w - 1, w,
			p->g == Gsmulh ? "sign_extend" : "zero_extend", w);
		smtterm(f, r, p->a, k, rk);
		fprintf(f, ") ((_ %s %d) ", p->g == Gsmulh ? "sign_extend" : "zero_extend", w);
		smtterm(f, r, p->b, k, rk);
		fprintf(f, ")))");
		return;
	case Gextsw:
	case Gextuw:
		fprintf(f, "((_ %s 32) ", p->g == Gextsw ? "sign_extend" : "zero_extend");
		smtterm(f, r, p->a, Kw, rk);
		fprintf(f, ")");
		return;
	case Gtrunc:
		fprintf(f, "((_ extract 31 0) ");
		smtterm(f, r, p->a, Kl, rk);
		fprintf(f, ")");
		return;
	}
	fprintf(f, "(%s ", gsmt[p->g]);
	smtterm(f, r, p->a, k, rk);
	if (p->b) {
		fprintf(f, " ");
		smtterm(f, r, p->b, k, rk);
	}
	fprintf(f, ")");
}

/* every (pow2 s) on the left: s below the width */
static void
smtpow2(FILE *f, CRule *r, Pat *p, int k)
{
	if (p->kind != POp)
		return;
	if (p->g == Gpow2) {
		fprintf(f, "(assert (bvult %s (_ bv%d %d)))\n", r->var[p->a->v],
			k == Kl ? 64 : 32, k == Kl ? 64 : 32);
		return;
	}
	smtpow2(f, r, p->a, k);
	if (p->b)
		smtpow2(f, r, p->b, k);
}

/* the variable of the (pow2 s) on the left, -1 for none */
static int
ppow2(Pat *p)
{
	int v;

	if (p->kind != POp)
		return -1;
	if (p->g == Gpow2)
		return p->a->v;
	if ((v = ppow2(p->a)) >= 0)
		return v;
	return p->b ? ppow2(p->b) : -1;
}

/* one obligation per rule and class, or per rule, class and value of an
 * enumerated variable (a mutant's in one file of several queries: it is
 * refuted when any answer is sat), and the folder against the solver
 * on samples; 0 or -1 */
int
eg_smt(char *dir)
{
	static const int64_t samp[] = {
		0, 1, 2, 3, 7, 31, 32, 63, 64, -1, -2, -7, 100, -100, 127, -128, 255,
		32767, -32768, 65535, 2147483647, -2147483647 - 1, 4294967295ll,
		3037000499ll, INT64_MAX, INT64_MIN,
	};
	enum { NSamp = sizeof samp / sizeof samp[0] };
	char path[4096];
	FILE *f;
	CRule *r;
	uint64_t v;
	/* a product rule's constant: small, the word bounds, near them */
	static const int64_t csamp[] = {
		0, 1, 2, 3, 5, 7, 10, 255, 1000003, 2147483647, -2147483647 - 1,
		4294967295ll, -1, -2, -3, -7, -100, -65537, 3037000499ll,
		1ll << 32, (1ll << 62) + 1, INT64_MAX, INT64_MIN, INT64_MIN + 1,
	};
	enum { NCSamp = sizeof csamp / sizeof csamp[0] };
	int n, k, c, v2, g, x, y, w, nob, pv, sv, ns, sh, split, chunk;
	Pat px, py, pg;
	CRule nor = {0};

	eg_rules_init();
	nob = 0;
	for (n = 0; n < eg_nrules; n++)
		for (k = Kw; k <= Kl; k++) {
			r = &eg_crules[n];
			if (r->only >= 0 && r->only != k)
				continue;
			w = k == Kl ? 64 : 32;
			/* one query per value of a variable the solver is slow on,
			 * each from scratch ((reset): incremental solving is
			 * slower): a (pow2 s) rule's shift amount, a symbolic 64-bit
			 * divisor being too slow; a product rule's constant (enumc)
			 * over samples, a symbolic product of two words being too
			 * slow; a constant the table names (smtenum) over all of
			 * 0..W-1 */
			pv = ppow2(r->lhs);
			sh = pv < 0 && r->enumc < 0 ? r->enumw : -1;
			ns = pv >= 0 || sh >= 0 ? w : r->enumc >= 0 ? NCSamp : 1;
			/* files of 8 queries, so the gate runs them on all cores
			 * (one file a query costs twice the CPU in z3 start-ups);
			 * a mutant's stay in one (one of them is sat) */
			split = ns > 1 && !r->mutant;
			chunk = 8;
			f = 0;
			for (sv = 0; sv < ns; sv++) {
				if (!f || (split && sv % chunk == 0)) {
					if (f)
						fclose(f);
					if (split)
						snprintf(path, sizeof path, "%s/eg.%s.%c.%d.smt2", dir,
							eg_rules[n].name, k == Kl ? 'l' : 'w', sv / chunk);
					else
						snprintf(path, sizeof path, "%s/eg.%s.%c.smt2", dir,
							eg_rules[n].name, k == Kl ? 'l' : 'w');
					f = fopen(path, "w");
					if (!f) {
						fprintf(stderr, "egraph: cannot write %s\n", path);
						return -1;
					}
					fprintf(f, "; expect %s\n; egraph rule %s (%s) at %c: %s => %s\n",
						r->mutant ? "sat" : "unsat", eg_rules[n].name,
						eg_rules[n].fam, k == Kl ? 'l' : 'w', eg_rules[n].lhs,
						eg_rules[n].rhs);
				} else
					fprintf(f, "(reset)\n");
				fprintf(f, "(set-logic QF_BV)\n");
				for (v2 = 0; v2 < r->nvar; v2++)
					fprintf(f, "(declare-const %s (_ BitVec %d))\n", r->var[v2],
						r->vk[v2] == Kw ? 32 : r->vk[v2] == Kl ? 64 : w);
				smtpow2(f, r, r->lhs, k);
				if (pv >= 0)
					fprintf(f, "(assert (= %s (_ bv%d %d)))\n", r->var[pv], sv, w);
				if (sh >= 0)
					fprintf(f, "(assert (= %s (_ bv%d %d)))\n", r->var[sh], sv, w);
				if (r->enumc >= 0 && pv < 0) {
					fprintf(f, "(assert (= %s ", r->var[r->enumc]);
					smtk(f, csamp[sv], r->vk[r->enumc] >= 0 ? r->vk[r->enumc] : k);
					fprintf(f, "))\n");
				}
				for (c = 0; c < 3 && r->cond[c]; c++) {
					fprintf(f, "(assert ");
					smtterm(f, r, r->cond[c], k, k);
					fprintf(f, ")\n");
				}
				fprintf(f, "(assert (not (= ");
				smtterm(f, r, r->lhs, k, k);
				fprintf(f, " ");
				if (GCMP(r->lhs->g) && !(r->rhs->kind == POp && GCMP(r->rhs->g))) {
					/* a compare's constant: true unless 0 */
					if (r->rhs->kind == PLit)
						fprintf(f, "%s", plit(r->rhs, k, k) ? "true" : "false");
					else {
						fprintf(f, "(not (= ");
						smtterm(f, r, r->rhs, k, k);
						fprintf(f, " (_ bv0 %d)))", w);
					}
				} else
					smtterm(f, r, r->rhs, k, k);
				fprintf(f, ")))\n(check-sat)\n");
			}
			fclose(f);
			nob++;
		}
	/* the folder: every sample pair agrees with the solver */
	for (k = Kw; k <= Kl; k++) {
		w = k == Kl ? 64 : 32;
		snprintf(path, sizeof path, "%s/eg.fold.%c.smt2", dir, k == Kl ? 'l' : 'w');
		f = fopen(path, "w");
		if (!f)
			return -1;
		fprintf(f, "; expect unsat\n; egraph constant folder (egfold) at %c\n"
			"(set-logic QF_BV)\n(assert (not (and true\n", k == Kl ? 'l' : 'w');
		for (g = Gadd; g <= Gcult; g++)
			for (x = 0; x < NSamp; x++)
				for (y = 0; y < NSamp; y++) {
					if (gunary(g) && y)
						break;
					if (!eg_fold(g, k, samp[x], samp[y], &v))
						continue;
					/* the extensions are of a w operand to l, the
					 * truncation of l to w: at their class only */
					if (((g == Gextsw || g == Gextuw) && k != Kl)
					|| (g == Gtrunc && k != Kw))
						continue;
					px = (Pat){.kind = PLit, .lit = samp[x]};
					py = (Pat){.kind = PLit, .lit = samp[y]};
					pg = (Pat){.kind = POp, .g = g, .a = &px,
						.b = gunary(g) ? 0 : &py};
					fprintf(f, " (= ");
					smtterm(f, &nor, &pg, k, k);
					fprintf(f, " ");
					if (GCMP(g))
						fprintf(f, "%s", v ? "true" : "false");
					else
						smtk(f, v, k);
					fprintf(f, ")\n");
				}
		fprintf(f, ")))\n(check-sat)\n");
		fclose(f);
		nob++;
	}
	return nob;
}
