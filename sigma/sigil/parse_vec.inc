/* Vector and mask values (book 29.15), included by parse_sigil.c.
 *
 * Reference lowering: a vec<T, N> or mask<N> temporary is held in a slot of
 * its own (the limb band's WideSlot machinery: wide_def/wide_slot), and every
 * vector instruction expands to one scalar operation per lane through that
 * memory. This fixes the semantics on every target; native SIMD lowering
 * replaces it per instruction.
 *
 * Lanes are read in canonical form for their type (sign- or zero-extended to
 * the register class) unless an operation needs the other view, and written
 * with a store of the lane's exact width, so slots always hold exact lane
 * bits. Mask slots hold one byte, 0 or 1, per lane. */

/* the vector or mask type that starts at the next token, without consuming
 * it (NULL if the next type is neither) */
static SigilType *
peek_vec_type(Parser *ps)
{
	Token t = peek_token(ps);
	SigilType *named;

	if (t.kind == TOK_IDENT && t.str_val
	&& (strcmp(t.str_val, "vec") == 0 || strcmp(t.str_val, "mask") == 0))
		return stype_void; /* a marker: the caller parses the type */
	if (t.kind == TOK_GLOBAL && (named = sigil_find_type(&ps->unit->types, t.str_val))
	&& (sigil_is_vec(named) || sigil_is_mask(named)))
		return named;
	return NULL;
}

static SigilType *
vec_elem(SigilType *ty)
{
	return sigil_unalias(ty)->u.vec.elem;
}

static uint
vec_lanes(SigilType *ty)
{
	return sigil_unalias(ty)->u.vec.lanes;
}

/* the register class of a lane */
static int
lane_cls(SigilType *lane)
{
	return sigil_unalias(lane)->qbe_cls;
}

static int
lane_bytes(SigilType *lane)
{
	return (int)sigil_unalias(lane)->size;
}

static int
lane_is_float(SigilType *lane)
{
	SigilType *u = sigil_unalias(lane);
	return u->kind == STY_F32 || u->kind == STY_F64;
}

/* address of byte offset off from base */
static Ref
vec_at(Parser *ps, Ref base, uint64_t off)
{
	Ref p;

	if (!off)
		return base;
	p = new_anon_temp(ps, "vlp", PCLS);
	emit_instruction(ps, Oadd, PCLS, p, base, make_int_con(ps, (int64_t)off));
	return p;
}

/* load lane i of a vector slot. view: -1 the lane type's own signedness,
 * 0 zero-extended, 1 sign-extended (integers only) */
static Ref
vlane_load(Parser *ps, Ref base, SigilType *lane, uint i, int view)
{
	int k = lane_cls(lane), n = lane_bytes(lane), op = Oload;
	uint bits;
	int sign;
	Ref r = new_anon_temp(ps, "vl", k);

	if (sigil_int_info(lane, &bits, &sign)) {
		if (view >= 0)
			sign = view;
		if (n == 1)
			op = sign ? Oloadsb : Oloadub;
		else if (n == 2)
			op = sign ? Oloadsh : Oloaduh;
	}
	emit_instruction(ps, op, k, r, vec_at(ps, base, (uint64_t)i * n), R);
	return r;
}

/* the lane as raw bits: an integer of its width (floats included) */
static Ref
vlane_load_bits(Parser *ps, Ref base, SigilType *lane, uint i, int *k)
{
	int n = lane_bytes(lane);
	int op = n == 1 ? Oloadub : n == 2 ? Oloaduh : Oload;
	Ref r;

	*k = n == 8 ? Kl : Kw;
	r = new_anon_temp(ps, "vb", *k);
	emit_instruction(ps, op, *k, r, vec_at(ps, base, (uint64_t)i * n), R);
	return r;
}

static int
store_op_bytes(int n, int fl)
{
	if (fl)
		return n == 4 ? Ostores : Ostored;
	return n == 1 ? Ostoreb : n == 2 ? Ostoreh : n == 4 ? Ostorew : Ostorel;
}

static void
vlane_store(Parser *ps, Ref base, SigilType *lane, uint i, Ref v)
{
	int n = lane_bytes(lane);
	emit_instruction(ps, store_op_bytes(n, lane_is_float(lane)), Kw, R, v,
		vec_at(ps, base, (uint64_t)i * n));
}

static void
vlane_store_bits(Parser *ps, Ref base, SigilType *lane, uint i, Ref v)
{
	int n = lane_bytes(lane);
	emit_instruction(ps, store_op_bytes(n, 0), Kw, R, v,
		vec_at(ps, base, (uint64_t)i * n));
}

/* Mask slots: mask<N> for N in {2, 4, 8} is 16 bytes, lane i filling
 * bytes [i*16/N, (i+1)*16/N); every other mask has one byte per lane.
 * Each lane is all ones or all zeros: what SSE/NEON compares produce,
 * and the mask a 16-byte vec<T, N> select wants. Vectors wider than one
 * register convert their chunks' masks to this layout (vchunk_mask). */
static int
mask_stride(uint n)
{
	return (n == 2 || n == 4 || n == 8) ? (int)(16 / n) : 1;
}

/* lane i of a mask slot as 0 or 1, in class k */
static Ref
mlane_load(Parser *ps, Ref base, uint i, int k, uint n)
{
	int s = mask_stride(n);
	Ref r = new_anon_temp(ps, "ml", k), t;

	emit_instruction(ps, Oloadub, k, r, vec_at(ps, base, s ? i * s : i), R);
	if (!s)
		return r;
	t = new_anon_temp(ps, "ml", k);
	emit_instruction(ps, Oand, k, t, r, make_int_con(ps, 1));
	return t;
}

/* write lane i of a mask slot from v (0 or 1, class Kw) */
static void
mlane_store(Parser *ps, Ref base, uint i, Ref v, uint n)
{
	int s = mask_stride(n);
	Ref m;

	if (!s) {
		emit_instruction(ps, Ostoreb, Kw, R, v, vec_at(ps, base, i));
		return;
	}
	if (s == 8) {
		Ref w = new_anon_temp(ps, "ms", Kl);
		emit_instruction(ps, Oextuw, Kl, w, v, R);
		v = w;
	}
	m = new_anon_temp(ps, "ms", s == 8 ? Kl : Kw);
	emit_instruction(ps, Osub, s == 8 ? Kl : Kw, m, make_int_con(ps, 0), v);
	emit_instruction(ps, store_op_bytes(s, 0), Kw, R, m, vec_at(ps, base, i * s));
}

/* copy size bytes from src to dst in the widest pieces their common
 * alignment allows */
static void
mem_copy_bytes(Parser *ps, Ref dst, Ref src, uint64_t size, int align)
{
	uint64_t off = 0;
	int n;

	/* a 64-bit target loads and stores 8 bytes at any address, as the
	 * blit lowering does (simpl.c): a vec<u8, 128> copy is 16 pairs,
	 * not 128 */
	if (SIGIL_PTRSZ == 8)
		align = 8;
	while (off < size) {
		for (n = 8; n > 1; n /= 2)
			if (n <= align && off + n <= size && off % n == 0)
				break;
		Ref r = new_anon_temp(ps, "vc", n == 8 ? Kl : Kw);
		int ld = n == 8 ? Oload : n == 4 ? Oload : n == 2 ? Oloaduh : Oloadub;
		emit_instruction(ps, ld, n == 8 ? Kl : Kw, r, vec_at(ps, src, off), R);
		emit_instruction(ps, store_op_bytes(n, 0), Kw, R, r, vec_at(ps, dst, off));
		off += n;
	}
}

/* Native tier: a 16-byte vector on a target with 128-bit SIMD ops (amd64
 * SSE2; not Windows, whose callee-saved xmm6-15 sigil saves only in part).
 * Its slot is read and written whole with qld/qst, so promote() lifts it
 * into an xmm register when nothing reads it lane by lane. */
static int
tgt_neon(void)
{
	return strncmp(T.name, "arm64", 5) == 0;
}

/* amd64 with --avx2: 32-byte chunks in ymm registers */
static int
tgt_avx2(void)
{
	return avx2 && strncmp(T.name, "amd64", 5) == 0 && !T.windows;
}

/* 64-bit integer compares and 32-bit multiplies: NEON, or SSE4 on any
 * AVX2 machine */
static int
tgt_q64(void)
{
	return tgt_neon() || tgt_avx2();
}

static int
vec_native(SigilType *ty)
{
	return sigil_is_q128(ty) && ((strncmp(T.name, "amd64", 5) == 0
		&& !T.windows) || tgt_neon());
}

/* Vectors and masks wider than one register run natively one 16-byte
 * chunk at a time when their size is a multiple of 16: the number of
 * chunks, or 0. qsplit() (mem.c) then gives each chunk a slot of its
 * own, so promote() can hold every chunk in a register. */
static int
vchunks(SigilType *ty)
{
	SigilType *u = sigil_unalias(ty);

	if (!u || (u->kind != STY_VEC && u->kind != STY_MASK))
		return 0;
	if (!((strncmp(T.name, "amd64", 5) == 0 && !T.windows) || tgt_neon()))
		return 0;
	if (tgt_avx2() && u->size % 32 == 0)
		return (int)(u->size / 32);
	return u->size && u->size % 16 == 0 ? (int)(u->size / 16) : 0;
}

/* the 16-byte type of one chunk of ty */
static SigilType *
vchunk_ty(SigilType *ty)
{
	SigilType *u = sigil_unalias(ty);

	uint cb = tgt_avx2() && u->size % 32 == 0 ? 32 : 16;

	if (u->size == cb)
		return ty;
	if (u->kind == STY_MASK)
		return sigil_type_mask(cb);
	return sigil_type_vec(u->u.vec.elem, (uint)(cb / u->u.vec.elem->size));
}

static Ref vec_at(Parser *ps, Ref, uint64_t);

/* the address of chunk c */
static Ref
vat(Parser *ps, Ref base, int c, SigilType *ct)
{
	return vec_at(ps, base, (uint64_t)c * sigil_unalias(ct)->size);
}

/* a Kd temp that holds one whole vector of type ty */
static Ref
qtemp(Parser *ps, SigilType *ty)
{
	Ref r = new_anon_temp(ps, "q", Kd);
	record_temp_ty(ps, ps->cur_fn->tmp[r.val].name, ty);
	if (sigil_unalias(ty)->size == 32)
		ps->cur_fn->ymm = 1; /* FP moves in this function go whole (ymm) */
	return r;
}

static Ref
qload(Parser *ps, Ref p, SigilType *ty)
{
	Ref r = qtemp(ps, ty);
	emit_instruction(ps, Oqld, Kd, r, p, R);
	curi[-1].sigil_ty = ty;
	return r;
}

static void
qstore(Parser *ps, Ref v, Ref p, SigilType *ty)
{
	emit_instruction(ps, Oqst, Kw, R, v, p);
	curi[-1].sigil_ty = ty;
	curi[-1].sigil_arg_ty[0] = ty;
}

/* r = op(x, y), a new whole-register temp of type ty */
static Ref
qbin(Parser *ps, int op, Ref x, Ref y, SigilType *ty)
{
	Ref r = qtemp(ps, ty);
	emit_instruction(ps, op, Kd, r, x, y);
	curi[-1].sigil_ty = ty;
	return r;
}

/* Splat sources: a vector temp built by `splat` and its scalar, so a shift
 * by a splat count can use SSE2's one-count shifts (book 29.15.2). */
typedef struct SplatSrc SplatSrc;
struct SplatSrc {
	Fn *fn;
	uint vec;
	Ref scalar;
	SplatSrc *next;
};

static void
splat_note(Parser *ps, Ref v, Ref scalar)
{
	SplatSrc *s = emalloc(sizeof *s);
	s->fn = ps->cur_fn;
	s->vec = v.val;
	s->scalar = scalar;
	s->next = ps->splat_srcs;
	ps->splat_srcs = s;
}

static int
splat_find(Parser *ps, Ref v, Ref *scalar)
{
	SplatSrc *s;

	if (rtype(v) != RTmp)
		return 0;
	for (s = ps->splat_srcs; s; s = s->next)
		if (s->fn == ps->cur_fn && s->vec == v.val) {
			*scalar = s->scalar;
			return 1;
		}
	return 0;
}

/* a 16-byte native mask = cmp(x, y) for a compare token (book 29.15.2):
 * pcmpeq/pcmpgt for 8/16/32-bit integers (unsigned by flipping the sign
 * bits), cmpps/cmppd for floats; R when there is no native form */
static Ref
qcompare(Parser *ps, TokenKind tk, SigilType *ty, Ref x, Ref y)
{
	SigilType *lane = vec_elem(ty), *mty = sigil_type_mask(vec_lanes(ty));

	if (sigil_unalias(ty)->size == 32)
		mty = sigil_type_mask(32); /* a ymm of all-ones lanes */
	int n = lane_bytes(lane), ix, gt, eq, swap = 0, neg = 0, op;
	Ref t;

	if (lane_is_float(lane)) {
		int d = n == 8;
		switch (tk) {
		case TOK_CEQ:  op = d ? Oqceqd : Oqceqs; break;
		case TOK_CNE:  op = d ? Oqcned : Oqcnes; break;
		case TOK_CSLT: op = d ? Oqcltd : Oqclts; break;
		case TOK_CSLE: op = d ? Oqcled : Oqcles; break;
		case TOK_CSGT: op = d ? Oqcltd : Oqclts; swap = 1; break;
		default:       op = d ? Oqcled : Oqcles; swap = 1; break;
		}
		return swap ? qbin(ps, op, y, x, mty) : qbin(ps, op, x, y, mty);
	}
	if (n == 8 && !tgt_q64())
		return R; /* pcmpeqq/pcmpgtq are SSE4 */
	ix = n == 1 ? 0 : n == 2 ? 1 : 2;
	eq = n == 8 ? Oqcmpeql : Oqcmpeqb + ix;
	gt = n == 8 ? Oqcmpgtl : Oqcmpgtb + ix;
	if (tk >= TOK_CULT) {
		/* unsigned order = signed order of the sign-flipped lanes */
		Ref sb = qtemp(ps, ty);
		emit_instruction(ps, n == 8 ? Oqsplatl : Oqsplatb + ix, Kd, sb,
			make_int_con(ps, n == 1 ? 0x80 : n == 2 ? 0x8000 : n == 4
			? (int64_t)0x80000000 : INT64_MIN), R);
		curi[-1].sigil_ty = ty;
		x = qbin(ps, Oqxor, x, sb, ty);
		y = qbin(ps, Oqxor, y, sb, ty);
		tk = tk - TOK_CULT + TOK_CSLT;
	}
	switch (tk) {
	case TOK_CEQ:  t = qbin(ps, eq, x, y, mty); break;
	case TOK_CNE:  t = qbin(ps, eq, x, y, mty); neg = 1; break;
	case TOK_CSGT: t = qbin(ps, gt, x, y, mty); break;
	case TOK_CSLT: t = qbin(ps, gt, y, x, mty); break;
	case TOK_CSLE: t = qbin(ps, gt, x, y, mty); neg = 1; break;
	default:       t = qbin(ps, gt, y, x, mty); neg = 1; break; /* sge */
	}
	if (neg) {
		Ref r = qtemp(ps, mty);
		emit_instruction(ps, Oqnot, Kd, r, t, R);
		curi[-1].sigil_ty = mty;
		t = r;
	}
	return t;
}

/* Chunk masks (lanes of w bytes, all ones/zeros) of a compare on a
 * vector of n lanes, narrowed in place to mask<n>'s layout (lanes of
 * mask_stride(n) bytes); returns the number of registers left. */
static int
mask_narrow(Parser *ps, Ref *p, int c, int w, uint n)
{
	SigilType *qt, *mct = vchunk_ty(sigil_type_mask(n));
	int j, st = mask_stride(n), y = 0;

	/* ymm parts (AVX2): each narrows into one xmm first */
	if (c) {
		SigilType *t0 = lookup_temp_ty(ps, ps->cur_fn->tmp[p[0].val].name);
		y = t0 && sigil_unalias(t0)->size == 32;
	}
	if (y && w > st) {
		int op = w == 8 ? Oynar64 : w == 4 ? Oynar32 : Oynar16;
		qt = w / 2 == st && sigil_unalias(mct)->size == 16 ? mct
			: sigil_type_mask(16);
		for (j = 0; j < c; j++) {
			Ref r = qtemp(ps, qt);
			emit_instruction(ps, op, Kd, r, p[j], R);
			curi[-1].sigil_ty = qt;
			p[j] = r;
		}
		w /= 2;
		y = 0;
	}
	while (w > st) {
		int op = w == 8 ? Oqnar64 : w == 4 ? Oqnar32 : Oqnar16;
		/* the last step yields registers of mask<n>'s own chunks */
		qt = w / 2 == st ? vchunk_ty(sigil_type_mask(n))
			: sigil_type_mask(16);
		if (sigil_unalias(qt)->size == 32)
			qt = sigil_type_mask(16);
		for (j = 0; j < c / 2; j++)
			p[j] = qbin(ps, op, p[2*j], p[2*j+1], qt);
		c /= 2;
		w /= 2;
	}
	/* xmm parts of a mask held in ymm chunks: pair them up */
	if (!y && sigil_unalias(mct)->size == 32) {
		for (j = 0; j < c / 2; j++)
			p[j] = qbin(ps, Oycat, p[2*j], p[2*j+1], mct);
		c /= 2;
	}
	return c;
}

/* the inverse: mask<n>'s registers widened in place to lanes of w bytes
 * (p must hold the result); returns the number of registers */
static int
mask_widen(Parser *ps, Ref *p, int c, uint n, int w)
{
	SigilType *qt = sigil_type_mask(16);
	int j, st = mask_stride(n);
	Ref x;

	if (tgt_avx2()) {
		/* AVX2: ymm mask parts split into xmm halves; ymm vector
		 * chunks take sign-extended pieces of an xmm (vpmovsx) */
		SigilType *mct = vchunk_ty(sigil_type_mask(n));
		int vy = (int)(32 / w) <= (int)n && (n * w) % 32 == 0;
		int f, q, op;
		Ref *xs;

		if (sigil_unalias(mct)->size == 32) {
			if (vy && st == w)
				return c; /* the same layout chunk for chunk */
			xs = emalloc(2 * c * sizeof *xs);
			for (j = 0; j < c; j++) {
				xs[2*j] = qbin(ps, Oylo, p[j], R, qt);
				xs[2*j+1] = qbin(ps, Oyhi, p[j], R, qt);
			}
			c *= 2;
			for (j = 0; j < c; j++)
				p[j] = xs[j];
			free(xs);
		}
		if (vy) {
			SigilType *yt = sigil_type_mask(32);
			f = w / (2 * st); /* ymm per xmm part */
			op = st == 1 ? (w == 2 ? Oysx12 : w == 4 ? Oysx14 : Oysx18)
				: st == 2 ? (w == 4 ? Oysx24 : Oysx28) : Oysx48;
			xs = emalloc(c * f * sizeof *xs);
			for (j = 0; j < c; j++)
				for (q = 0; q < f; q++) {
					x = p[j];
					if (q)
						x = qbin(ps, Oqsrl, p[j], KI(q * 16 / f), qt);
					xs[j*f+q] = qbin(ps, op, x, R, yt);
				}
			c *= f;
			for (j = 0; j < c; j++)
				p[j] = xs[j];
			free(xs);
			return c;
		}
	}

	while (st < w) {
		int lo = st == 1 ? Oqzlo8 : st == 2 ? Oqzlo16 : Oqzlo32;
		int hi = st == 1 ? Oqzhi8 : st == 2 ? Oqzhi16 : Oqzhi32;
		for (j = c - 1; j >= 0; j--) {
			x = p[j];
			p[2*j+1] = qbin(ps, hi, x, x, qt);
			p[2*j] = qbin(ps, lo, x, x, qt);
		}
		c *= 2;
		st *= 2;
	}
	return c;
}

/* shifts by per-lane counts: NEON at every width; AVX2 at 32/64 bits
 * (no 64-bit arithmetic right shift) */
static int
qshiftv_ok(TokenKind tk, SigilType *lane)
{
	int n = lane_bytes(lane);

	if (tgt_neon())
		return 1;
	if (!tgt_avx2() || n < 4)
		return 0;
	return !(tk == TOK_SAR && n == 8);
}

/* A native compare's per-chunk masks before they are narrowed to the
 * mask's own layout. The compare defines the mask, so it dominates every
 * use: select/any/all of that mask read these registers directly instead
 * of narrowing and widening again. */
typedef struct MaskChunks MaskChunks;
struct MaskChunks {
	Fn *fn;
	uint tmp;       /* the mask temp */
	int w;          /* lane bytes of the compared vectors */
	int nc;         /* chunks */
	SigilType *ct;  /* the chunk type */
	Ref *p;
	MaskChunks *next;
};

static void
mchunk_note(Parser *ps, Ref m, int w, int nc, SigilType *ct, Ref *p)
{
	MaskChunks *c = emalloc(sizeof *c);
	c->fn = ps->cur_fn;
	c->tmp = m.val;
	c->w = w;
	c->nc = nc;
	c->ct = ct;
	c->p = emalloc(nc * sizeof *c->p);
	memcpy(c->p, p, nc * sizeof *p);
	c->next = ps->mchunks;
	ps->mchunks = c;
}

static MaskChunks *
mchunk_find(Parser *ps, Ref m)
{
	MaskChunks *c;

	if (rtype(m) != RTmp)
		return NULL;
	for (c = ps->mchunks; c; c = c->next)
		if (c->fn == ps->cur_fn && c->tmp == m.val)
			return c;
	return NULL;
}

/* a compare whose lanes have a native form */
static int
qcompare_ok(SigilType *lane)
{
	return lane_is_float(lane) || lane_bytes(lane) < 8 || tgt_q64();
}

/* the 128-bit op for a lane-wise instruction, or -1 */
static int
qop_for(TokenKind tk, SigilType *lane)
{
	int n = lane_bytes(lane), fl = lane_is_float(lane);
	int ix = n == 1 ? 0 : n == 2 ? 1 : n == 4 ? 2 : 3;

	switch (tk) {
	case TOK_ADD:
		return fl ? (n == 4 ? Oqadds : Oqaddd) : Oqaddb + ix;
	case TOK_SUB:
		return fl ? (n == 4 ? Oqsubs : Oqsubd) : Oqsubb + ix;
	case TOK_MUL:
		if (fl)
			return n == 4 ? Oqmuls : Oqmuld;
		if (n == 4 && tgt_q64())
			return Oqmulw;
		return n == 2 ? Oqmulh : -1; /* pmulld is SSE4.1 */
	case TOK_DIV:
		return fl ? (n == 4 ? Oqdivs : Oqdivd) : -1;
	case TOK_AND: return fl ? -1 : Oqand;
	case TOK_OR:  return fl ? -1 : Oqor;
	case TOK_XOR: return fl ? -1 : Oqxor;
	default:
		return -1;
	}
}

/* lane-type index: b h w l s d */
static int
qlane_ix(SigilType *lane)
{
	int n = lane_bytes(lane);
	if (lane_is_float(lane))
		return n == 4 ? 4 : 5;
	return n == 1 ? 0 : n == 2 ? 1 : n == 4 ? 2 : 3;
}

/* copy one memory-held value of type ty (a vector, mask, or limb-band
 * integer) into another slot */
static void
mem_value_copy(Parser *ps, Ref dst, Ref src, SigilType *ty)
{
	SigilType *u = sigil_unalias(ty);

	if (sigil_is_wide(u)) {
		WCALL("__sigil_w_copy", dst, src, KI(wide_nl(u)));
		return;
	}
	if (vchunks(u)) {
		SigilType *ct = vchunk_ty(u);
		int c;
		for (c = 0; c < vchunks(u); c++)
			qstore(ps, qload(ps, vat(ps, src, c, ct), ct), vat(ps, dst, c, ct), ct);
		return;
	}
	mem_copy_bytes(ps, dst, src, u->size, u->align ? u->align : 1);
}

/* a vector or mask operand: a temporary of exactly type ty (S071) */
static Ref
vec_operand(Parser *ps, SigilType *ty)
{
	Token t = peek_token(ps);
	SigilType *actual;

	if (t.kind != TOK_TEMP)
		parse_err(ps, "a %s operand must be a temporary; build constants "
			"with splat and insert", type_desc(ty));
	actual = lookup_temp_ty(ps, t.str_val);
	if (actual && !sigil_type_equal(actual, ty))
		verr(STypeMismatch, "%s:%d: operand %%%s has type %s, expected %s",
			ps->src_path, t.line, t.str_val, type_desc(actual), type_desc(ty));
	return parse_operand(ps, ty);
}

static SigilType *
parse_vec_type_of(Parser *ps, int want_mask)
{
	SigilType *ty = parse_sigil_type(ps);
	if (want_mask ? !sigil_is_mask(ty) : !sigil_is_vec(ty))
		parse_err(ps, "expected a %s type, got %s",
			want_mask ? "mask<N>" : "vec<T, N>", type_desc(ty));
	return ty;
}

static uint
lane_index(Parser *ps, uint limit, const char *op)
{
	Token t = get_token(ps);
	if (t.kind != TOK_INT)
		parse_err(ps, "%s needs a constant lane index", op);
	if (t.int_val < 0 || (uint64_t)t.int_val >= limit)
		parse_err(ps, "%s lane index %"PRId64" is out of range (0..%u)",
			op, t.int_val, limit - 1);
	return (uint)t.int_val;
}

static int
vec_cmp_op(TokenKind tk, int k)
{
	static const int w[] = { Oceqw, Ocnew, Ocsltw, Ocslew, Ocsgtw, Ocsgew,
		Ocultw, Oculew, Ocugtw, Ocugew };
	static const int l[] = { Oceql, Ocnel, Ocsltl, Ocslel, Ocsgtl, Ocsgel,
		Ocultl, Oculel, Ocugtl, Ocugel };
	static const int s[] = { Oceqs, Ocnes, Oclts, Ocles, Ocgts, Ocges };
	static const int d[] = { Oceqd, Ocned, Ocltd, Ocled, Ocgtd, Ocged };
	int i = tk - TOK_CEQ;

	switch (k) {
	case Kw: return w[i];
	case Kl: return l[i];
	case Ks: return s[i];
	default: return d[i];
	}
}

/* the vector form of a binary, unary, or comparison instruction; the type
 * is the next token */
static void
parse_vec_lanewise(Parser *ps, Token dest_tok, Token op_tok)
{
	SigilType *ty = parse_sigil_type(ps);
	TokenKind tk = op_tok.kind;
	int unary = tk == TOK_NEG || tk == TOK_NOT;
	int cmp = tk >= TOK_CEQ && tk <= TOK_CUGE;
	Ref a, b = R, d, x, y, r;
	uint n, i;

	if (!sigil_is_vec(ty) && !sigil_is_mask(ty))
		parse_err(ps, "internal: not a vector type");
	n = vec_lanes(ty);
	a = vec_operand(ps, ty);
	if (!unary) {
		expect_token(ps, TOK_COMMA);
		b = vec_operand(ps, ty);
	}

	if (sigil_is_mask(ty)) {
		/* and/or/xor/not on masks (book 29.15.4) */
		int op;
		switch (tk) {
		case TOK_AND: op = Oand; break;
		case TOK_OR:  op = Oor; break;
		case TOK_XOR: case TOK_NOT: op = Oxor; break;
		default:
			parse_err(ps, "%s is not a mask operation", op_tok.str_val
				? op_tok.str_val : "this");
			return;
		}
		d = wide_def(ps, dest_tok.str_val, ty);
		if (vchunks(ty)) {
			SigilType *ct = vchunk_ty(ty);
			int c;
			for (c = 0; c < vchunks(ty); c++) {
				x = qload(ps, vat(ps, a, c, ct), ct);
				if (unary) {
					r = qtemp(ps, ct);
					emit_instruction(ps, Oqnot, Kd, r, x, R);
					curi[-1].sigil_ty = ct;
				} else
					r = qbin(ps, op == Oand ? Oqand : op == Oor ? Oqor
						: Oqxor, x, qload(ps, vat(ps, b, c, ct), ct), ct);
				qstore(ps, r, vat(ps, d, c, ct), ct);
			}
			return;
		}
		for (i = 0; i < n; i++) {
			x = mlane_load(ps, a, i, Kw, n);
			y = unary ? make_int_con(ps, 1) : mlane_load(ps, b, i, Kw, n);
			r = new_anon_temp(ps, "mr", Kw);
			emit_instruction(ps, op, Kw, r, x, y);
			mlane_store(ps, d, i, r, n);
		}
		return;
	}

	SigilType *lane = vec_elem(ty);
	int k = lane_cls(lane), fl = lane_is_float(lane);
	int w = lane_bytes(lane) * 8, view = -1, op = Oadd;

	switch (tk) {
	case TOK_ADD: op = Oadd; break;
	case TOK_SUB: op = Osub; break;
	case TOK_MUL: op = Omul; break;
	case TOK_DIV: op = Odiv; view = 1; break;
	case TOK_NEG: op = fl ? Oneg : Osub; break;
	case TOK_UDIV: op = Oudiv; view = 0; break;
	case TOK_REM:  op = Orem; view = 1; break;
	case TOK_UREM: op = Ourem; view = 0; break;
	case TOK_AND:  op = Oand; break;
	case TOK_OR:   op = Oor; break;
	case TOK_XOR: case TOK_NOT: op = Oxor; break;
	case TOK_SHL:  op = Oshl; break;
	case TOK_SHR:  op = Oshr; view = 0; break;
	case TOK_SAR:  op = Osar; view = 1; break;
	case TOK_CSLT: case TOK_CSLE: case TOK_CSGT: case TOK_CSGE:
		view = 1;
		break;
	case TOK_CULT: case TOK_CULE: case TOK_CUGT: case TOK_CUGE:
		view = 0;
		break;
	case TOK_CEQ: case TOK_CNE:
		break;
	default:
		parse_err(ps, "%s has no vector form", op_tok.str_val
			? op_tok.str_val : "this instruction");
	}
	if (fl) {
		switch (tk) {
		case TOK_ADD: case TOK_SUB: case TOK_MUL: case TOK_DIV:
		case TOK_NEG: case TOK_CEQ: case TOK_CNE: case TOK_CSLT:
		case TOK_CSLE: case TOK_CSGT: case TOK_CSGE:
			break;
		default:
			parse_err(ps, "%s needs integer lanes, not %s", op_tok.str_val
				? op_tok.str_val : "this instruction", type_desc(ty));
		}
		view = -1;
	}

	d = wide_def(ps, dest_tok.str_val, cmp ? sigil_type_mask(n) : ty);
	if (cmp && vchunks(ty) && vchunks(sigil_type_mask(n))
	&& qcompare_ok(lane)) {
		SigilType *ct = vchunk_ty(ty), *mty = sigil_type_mask(n);
		SigilType *mct = vchunk_ty(mty);
		int c, nc = vchunks(ty);
		Ref *p = emalloc(nc * sizeof *p);
		for (c = 0; c < nc; c++)
			p[c] = qcompare(ps, tk, ct, qload(ps, vat(ps, a, c, ct), ct),
				qload(ps, vat(ps, b, c, ct), ct));
		mchunk_note(ps, d, lane_bytes(lane), nc, ct, p);
		nc = mask_narrow(ps, p, nc, lane_bytes(lane), n);
		for (c = 0; c < nc; c++)
			qstore(ps, p[c], vat(ps, d, c, mct), mct);
		record_temp_ty(ps, dest_tok.str_val, mty);
		free(p);
		return;
	}
	if (vchunks(ty) && (tk == TOK_SHL || tk == TOK_SHR || tk == TOK_SAR)
	&& lane_bytes(lane) > 1 && !(tk == TOK_SAR && lane_bytes(lane) == 8)
	&& splat_find(ps, b, &y)) {
		/* one count for every lane: psll/psrl/psra by the count
		 * (mod the lane width) in the low 64 bits of a register */
		int lk = lane_cls(lane), ix = lane_bytes(lane) == 2 ? 0
			: lane_bytes(lane) == 4 ? 1 : 2;
		Ref c = new_anon_temp(ps, "qc", lk), cv;
		emit_instruction(ps, Oand, lk, c, y, make_int_con(ps, w - 1));
		if (lk == Kw) {
			Ref c64 = new_anon_temp(ps, "qc", Kl);
			emit_instruction(ps, Oextuw, Kl, c64, c, R);
			c = c64;
		}
		SigilType *ct = vchunk_ty(ty);
		int ch;
		cv = qtemp(ps, ct);
		emit_instruction(ps, Oqsplatl, Kd, cv, c, R);
		curi[-1].sigil_ty = ct;
		for (ch = 0; ch < vchunks(ty); ch++) {
			r = qbin(ps, (tk == TOK_SHL ? Oqshlh : tk == TOK_SHR ? Oqshrh
				: Oqsarh) + ix, qload(ps, vat(ps, a, ch, ct), ct), cv, ct);
			qstore(ps, r, vat(ps, d, ch, ct), ct);
		}
		return;
	}
	if (vchunks(ty) && (tk == TOK_SHL || tk == TOK_SHR || tk == TOK_SAR)
	&& qshiftv_ok(tk, lane)) {
		/* per-lane counts, reduced mod the lane width first */
		SigilType *ct = vchunk_ty(ty);
		int ch, ix = qlane_ix(lane), base = tk == TOK_SHL ? Oqshlv8
			: tk == TOK_SHR ? Oqshrv8 : Oqsarv8;
		Ref wm = qtemp(ps, ct);
		emit_instruction(ps, Oqsplatb + ix, Kd, wm, KI(w - 1), R);
		curi[-1].sigil_ty = ct;
		for (ch = 0; ch < vchunks(ty); ch++) {
			Ref cnt = qbin(ps, Oqand, qload(ps, vat(ps, b, ch, ct), ct), wm, ct);
			qstore(ps, qbin(ps, base + ix, qload(ps, vat(ps, a, ch, ct), ct), cnt, ct),
				vat(ps, d, ch, ct), ct);
		}
		return;
	}
	if (vchunks(ty) && !unary && !cmp && qop_for(tk, lane) >= 0) {
		SigilType *ct = vchunk_ty(ty);
		int c;
		for (c = 0; c < vchunks(ty); c++) {
			x = qload(ps, vat(ps, a, c, ct), ct);
			y = qload(ps, vat(ps, b, c, ct), ct);
			qstore(ps, qbin(ps, qop_for(tk, lane), x, y, ct), vat(ps, d, c, ct), ct);
		}
		return;
	}
	for (i = 0; i < n; i++) {
		x = vlane_load(ps, a, lane, i, view);
		if (cmp) {
			y = vlane_load(ps, b, lane, i, view);
			r = new_anon_temp(ps, "vr", Kw);
			emit_instruction(ps, vec_cmp_op(tk, k), Kw, r, x, y);
			mlane_store(ps, d, i, r, n);
			continue;
		}
		r = new_anon_temp(ps, "vr", k);
		if (tk == TOK_NEG && !fl)
			emit_instruction(ps, Osub, k, r, make_int_con(ps, 0), x);
		else if (tk == TOK_NEG)
			emit_instruction(ps, Oneg, k, r, x, R);
		else if (tk == TOK_NOT)
			emit_instruction(ps, Oxor, k, r, x, make_int_con(ps, -1));
		else {
			y = vlane_load(ps, b, lane, i,
				(tk == TOK_SHL || tk == TOK_SHR || tk == TOK_SAR) ? 0 : view);
			if (tk == TOK_SHL || tk == TOK_SHR || tk == TOK_SAR) {
				/* the count is taken modulo the lane width */
				Ref c = new_anon_temp(ps, "vsh", k);
				emit_instruction(ps, Oand, k, c, y, make_int_con(ps, w - 1));
				y = c;
			}
			emit_instruction(ps, op, k, r, x, y);
		}
		vlane_store(ps, d, lane, i, r);
	}
	/* the dest's recorded type is the mask for a compare */
	if (cmp)
		record_temp_ty(ps, dest_tok.str_val, sigil_type_mask(n));
}

/* splat/extract/insert/shuffle/select/any/all (book 29.15.3-4); returns 0
 * when name is not one of them */
static int
parse_vec_special(Parser *ps, Token dest_tok, const char *name)
{
	SigilType *ty, *lane;
	Ref a, b, x, d, m, r, t1, t2;
	uint n, i, idx;
	int k;

	if (strcmp(name, "splat") == 0) {
		ty = parse_vec_type_of(ps, 0);
		lane = vec_elem(ty);
		x = parse_operand(ps, lane);
		d = wide_def(ps, dest_tok.str_val, ty);
		splat_note(ps, d, x);
		if (vchunks(ty)) {
			SigilType *ct = vchunk_ty(ty);
			int c;
			r = qtemp(ps, ct);
			emit_instruction(ps, Oqsplatb + qlane_ix(lane), Kd, r, x, R);
			curi[-1].sigil_ty = ct;
			for (c = 0; c < vchunks(ty); c++)
				qstore(ps, r, vat(ps, d, c, ct), ct);
			return 1;
		}
		for (i = 0; i < vec_lanes(ty); i++)
			vlane_store(ps, d, lane, i, x);
		return 1;
	}
	if (strcmp(name, "extract") == 0) {
		ty = parse_vec_type_of(ps, 0);
		lane = vec_elem(ty);
		a = vec_operand(ps, ty);
		expect_token(ps, TOK_COMMA);
		idx = lane_index(ps, vec_lanes(ty), "extract");
		d = get_temp_ref(ps, dest_tok.str_val, lane_cls(lane));
		record_temp_ty(ps, dest_tok.str_val, lane);
		if (vchunks(ty)) {
			uint bits, per = (uint)sigil_unalias(vchunk_ty(ty))->size
				/ lane_bytes(lane);
			int sign, k = lane_cls(lane), ix = qlane_ix(lane);
			Ref raw = ix <= 1 ? new_anon_temp(ps, "qe", k) : d;
			emit_instruction(ps, Oqextb + ix, k, raw, qload(ps, vat(ps, a, idx / per,
				vchunk_ty(ty)), vchunk_ty(ty)), KI(idx % per));
			curi[-1].sigil_arg_ty[0] = vchunk_ty(ty);
			if (ix <= 1) {
				/* qextb/qexth give the lane zero-extended */
				sigil_int_info(lane, &bits, &sign);
				emit_instruction(ps, ix ? (sign ? Oextsh : Oextuh)
					: (sign ? Oextsb : Oextub), k, d, raw, R);
			}
			return 1;
		}
		x = vlane_load(ps, a, lane, idx, -1);
		emit_instruction(ps, Ocopy, lane_cls(lane), d, x, R);
		return 1;
	}
	if (strcmp(name, "insert") == 0) {
		ty = parse_vec_type_of(ps, 0);
		lane = vec_elem(ty);
		a = vec_operand(ps, ty);
		expect_token(ps, TOK_COMMA);
		x = parse_operand(ps, lane);
		expect_token(ps, TOK_COMMA);
		idx = lane_index(ps, vec_lanes(ty), "insert");
		d = wide_def(ps, dest_tok.str_val, ty);
		if (vchunks(ty)) {
			/* pinsrw, one 16-bit word at a time; float lanes move
			 * their bits to an integer register first; a byte lane
			 * merges into its word. Other chunks are copied. */
			int nb = lane_bytes(lane), j, ik = nb == 8 ? Kl : Kw, c;
			SigilType *ct = vchunk_ty(ty);
			uint per = (uint)sigil_unalias(ct)->size / nb, tc = idx / per;
			Ref v, xi = x, t;
			for (c = 0; c < vchunks(ty); c++)
				if ((uint)c != tc)
					qstore(ps, qload(ps, vat(ps, a, c, ct), ct), vat(ps, d, c, ct), ct);
			ty = ct;
			a = vat(ps, a, tc, ct);
			d = vat(ps, d, tc, ct);
			idx %= per;
			v = qload(ps, a, ty);
			if (lane_is_float(lane)) {
				int fk = nb == 4 ? Ks : Kd;
				t = new_anon_temp(ps, "qi", fk);
				emit_instruction(ps, Ocopy, fk, t, x, R);
				xi = new_anon_temp(ps, "qi", ik);
				emit_instruction(ps, Ocast, ik, xi, t, R);
			}
			if (nb == 1) {
				Ref wv = new_anon_temp(ps, "qi", Kw), xb, keep, part;
				emit_instruction(ps, Oqexth, Kw, wv, v, KI(idx / 2));
				curi[-1].sigil_arg_ty[0] = ty;
				xb = new_anon_temp(ps, "qi", Kw);
				emit_instruction(ps, Oand, Kw, xb, xi, KI(0xff));
				keep = new_anon_temp(ps, "qi", Kw);
				emit_instruction(ps, Oand, Kw, keep, wv,
					KI(idx % 2 ? 0xff : 0xff00));
				part = xb;
				if (idx % 2) {
					part = new_anon_temp(ps, "qi", Kw);
					emit_instruction(ps, Oshl, Kw, part, xb, KI(8));
				}
				t = new_anon_temp(ps, "qi", Kw);
				emit_instruction(ps, Oor, Kw, t, keep, part);
				v = qbin(ps, Oqins0 + idx / 2, v, t, ty);
			} else
				for (j = 0; j < nb / 2; j++) {
					Ref piece = xi, pw;
					int64_t cv;
					if (is_int_const(ps, xi, &cv)) {
						/* a constant: its words directly */
						v = qbin(ps, Oqins0 + idx * (nb / 2) + j, v,
							KI(((uint64_t)cv >> (16 * j)) & 0xffff), ty);
						continue;
					}
					if (j) {
						piece = new_anon_temp(ps, "qi", ik);
						emit_instruction(ps, Oshr, ik, piece, xi,
							KI(16 * j));
					}
					pw = piece;
					if (ik == Kl) {
						pw = new_anon_temp(ps, "qi", Kw);
						emit_instruction(ps, Ocopy, Kw, pw, piece, R);
					}
					v = qbin(ps, Oqins0 + idx * (nb / 2) + j, v, pw, ty);
				}
			qstore(ps, v, d, ty);
			return 1;
		}
		mem_value_copy(ps, d, a, ty);
		vlane_store(ps, d, lane, idx, x);
		return 1;
	}
	if (strcmp(name, "shuffle") == 0) {
		uint sel[SIGIL_MAX_LANES];
		ty = parse_vec_type_of(ps, 0);
		lane = vec_elem(ty);
		n = vec_lanes(ty);
		a = vec_operand(ps, ty);
		expect_token(ps, TOK_COMMA);
		b = vec_operand(ps, ty);
		expect_token(ps, TOK_COMMA);
		expect_token(ps, TOK_LBRACKET);
		i = 0;
		while (peek_token(ps).kind != TOK_RBRACKET) {
			if (i == SIGIL_MAX_LANES)
				parse_err(ps, "shuffle has more than %u indices",
					SIGIL_MAX_LANES);
			sel[i++] = lane_index(ps, 2 * n, "shuffle");
			if (peek_token(ps).kind == TOK_COMMA)
				get_token(ps);
			else
				break;
		}
		expect_token(ps, TOK_RBRACKET);
		if (!i)
			parse_err(ps, "shuffle needs at least one index");
		d = wide_def(ps, dest_tok.str_val, sigil_type_vec(lane, i));
		if (vec_native(ty) && i == n && lane_bytes(lane) >= 4) {
			/* each half of the result from one source: pshufd that
			 * source's lanes into its low half, then punpcklqdq;
			 * one pshufd when both halves share a source */
			uint h = n / 2, j;
			int w2 = lane_bytes(lane) / 4; /* 32-bit words per lane */
			Ref src[2];
			int imm[2] = {0, 0}, ok = 1, full = 0;
			for (j = 0; j < n; j++)
				if ((sel[j] < n) != (sel[j / h * h] < n))
					ok = 0;
			if (ok) {
				for (j = 0; j < n; j++) {
					int e = (int)(sel[j] % n), q;
					for (q = 0; q < w2; q++) {
						int word = e * w2 + q, pos = (int)(j % h) * w2 + q;
						imm[j / h] |= word << (2 * pos);
						full |= word << (2 * ((int)j * w2 + q));
					}
				}
				src[0] = sel[0] < n ? a : b;
				src[1] = sel[h] < n ? a : b;
				if (req(src[0], src[1]))
					r = qbin(ps, Oqshuf, qload(ps, src[0], ty), KI(full), ty);
				else {
					t1 = qbin(ps, Oqshuf, qload(ps, src[0], ty), KI(imm[0]), ty);
					t2 = qbin(ps, Oqshuf, qload(ps, src[1], ty), KI(imm[1]), ty);
					r = qbin(ps, Oqunpcklq, t1, t2, ty);
				}
				qstore(ps, r, d, ty);
				return 1;
			}
		}
		for (idx = 0; idx < i; idx++) {
			x = vlane_load_bits(ps, sel[idx] < n ? a : b, lane,
				sel[idx] % n, &k);
			vlane_store_bits(ps, d, lane, idx, x);
		}
		return 1;
	}
	if (strcmp(name, "select") == 0) {
		ty = parse_vec_type_of(ps, 0);
		lane = vec_elem(ty);
		n = vec_lanes(ty);
		m = vec_operand(ps, sigil_type_mask(n));
		expect_token(ps, TOK_COMMA);
		a = vec_operand(ps, ty);
		expect_token(ps, TOK_COMMA);
		b = vec_operand(ps, ty);
		d = wide_def(ps, dest_tok.str_val, ty);
		if (vchunks(ty) && vchunks(sigil_type_mask(n))) {
			/* (a & m) | (~m & b), with the mask widened to the
			 * vector's lane width, chunk by chunk */
			SigilType *mty = sigil_type_mask(n), *ct = vchunk_ty(ty);
			SigilType *mct = vchunk_ty(mty);
			int c, nc = vchunks(ty), mc = vchunks(mty);
			Ref *p = emalloc(2 * (nc > mc ? nc : mc) * sizeof *p);
			MaskChunks *mk = mchunk_find(ps, m);
			if (mk && mk->w == lane_bytes(lane) && mk->nc == nc
			&& sigil_unalias(mk->ct)->size == sigil_unalias(ct)->size)
				/* the compare's own lane masks */
				memcpy(p, mk->p, nc * sizeof *p);
			else {
				for (c = 0; c < mc; c++)
					p[c] = qload(ps, vat(ps, m, c, mct), mct);
				mask_widen(ps, p, mc, n, lane_bytes(lane));
			}
			for (c = 0; c < nc; c++) {
				t1 = qbin(ps, Oqand, qload(ps, vat(ps, a, c, ct), ct), p[c], ct);
				t2 = qbin(ps, Oqandn, p[c], qload(ps, vat(ps, b, c, ct), ct), ct);
				qstore(ps, qbin(ps, Oqor, t1, t2, ct), vat(ps, d, c, ct), ct);
			}
			free(p);
			return 1;
		}
		for (i = 0; i < n; i++) {
			/* r = b ^ ((a ^ b) & -m), on the lanes' bits */
			x = vlane_load_bits(ps, a, lane, i, &k);
			Ref y = vlane_load_bits(ps, b, lane, i, &k);
			Ref mi = mlane_load(ps, m, i, k, n);
			Ref neg = new_anon_temp(ps, "vm", k);
			emit_instruction(ps, Osub, k, neg, make_int_con(ps, 0), mi);
			t1 = new_anon_temp(ps, "vs", k);
			emit_instruction(ps, Oxor, k, t1, x, y);
			t2 = new_anon_temp(ps, "vs", k);
			emit_instruction(ps, Oand, k, t2, t1, neg);
			r = new_anon_temp(ps, "vs", k);
			emit_instruction(ps, Oxor, k, r, y, t2);
			vlane_store_bits(ps, d, lane, i, r);
		}
		return 1;
	}
	if (strcmp(name, "any") == 0 || strcmp(name, "all") == 0) {
		int all = name[1] == 'l';
		ty = parse_vec_type_of(ps, 1);
		m = vec_operand(ps, ty);
		n = vec_lanes(ty);
		if (vchunks(ty)) {
			Ref bits = new_anon_temp(ps, "qm", Kw), mv;
			SigilType *mct = vchunk_ty(ty);
			int c;
			d = get_temp_ref(ps, dest_tok.str_val, Kw);
			record_temp_ty(ps, dest_tok.str_val, ps->unit->types.i1);
			/* fold the chunks into one register first */
			MaskChunks *mk = mchunk_find(ps, m);
			if (mk) {
				/* the compare's own lane masks: any byte layout
				 * of all-ones lanes answers any/all alike */
				mct = lookup_temp_ty(ps, ps->cur_fn->tmp[mk->p[0].val].name);
				mv = mk->p[0];
				for (c = 1; c < mk->nc; c++)
					mv = qbin(ps, all ? Oqand : Oqor, mv, mk->p[c], mct);
			} else {
				mv = qload(ps, vat(ps, m, 0, mct), mct);
				for (c = 1; c < vchunks(ty); c++)
					mv = qbin(ps, all ? Oqand : Oqor, mv,
						qload(ps, vat(ps, m, c, mct), mct), mct);
			}
			ty = mct;
			if (tgt_neon()) {
				/* umaxv/uminv: some/every byte set (lanes are
				 * all ones or all zeros) */
				emit_instruction(ps, all ? Oqminv : Oqmaxv, Kw, bits,
					mv, R);
				emit_instruction(ps, Ocnew, Kw, d, bits, make_int_con(ps, 0));
				return 1;
			}
			emit_instruction(ps, Oqmovmsk, Kw, bits, mv, R);
			curi[-1].sigil_arg_ty[0] = mct;
			emit_instruction(ps, all ? Oceqw : Ocnew, Kw, d, bits,
				make_int_con(ps, !all ? 0 : sigil_unalias(mct)->size == 32
				? (int64_t)0xffffffff : 0xffff));
			return 1;
		}
		r = mlane_load(ps, m, 0, Kw, n);
		for (i = 1; i < n; i++) {
			Ref acc = new_anon_temp(ps, "ma", Kw);
			emit_instruction(ps, all ? Oand : Oor, Kw, acc, r,
				mlane_load(ps, m, i, Kw, n));
			r = acc;
		}
		d = get_temp_ref(ps, dest_tok.str_val, Kw);
		record_temp_ty(ps, dest_tok.str_val, ps->unit->types.i1);
		emit_instruction(ps, Ocopy, Kw, d, r, R);
		return 1;
	}
	return 0;
}

/* load/store of a whole vector (book 29.15.5) */
static void
vec_load(Parser *ps, Token dest_tok, SigilType *ty, Ref ptr)
{
	Ref d;
	if (sigil_is_mask(ty))
		parse_err(ps, "a mask has no memory layout and cannot be loaded");
	d = wide_def(ps, dest_tok.str_val, ty);
	mem_value_copy(ps, d, ptr, ty);
}

static void
vec_store(Parser *ps, SigilType *ty, Ref val, Ref ptr)
{
	if (sigil_is_mask(ty))
		parse_err(ps, "a mask has no memory layout and cannot be stored");
	mem_value_copy(ps, ptr, val, ty);
}
