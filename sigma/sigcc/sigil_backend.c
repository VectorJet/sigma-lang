// sigIL backend: sigcc, Sigma's C compiler
// (Sigma book 26.4.1-26.4.2). C is lowered into sigIL text, which flows
// through the same sigil backend as Sigma code.
//
// The lowering is deliberately plain:
//   - every local lives in an entry-block alloca;
//   - a pointer value is a ptr(u8) address, bitcast to ptr(T) at each load
//     or store (sigil types its memory accesses);
//   - a struct or union value is the address of its storage, copied in
//     chunks on assignment and passed or returned as a sigil aggregate;
//   - &&, || and ?: go through a slot instead of phi nodes;
//   - long double (binary128 on arm64 and rv64) is an aggregate { f128 },
//     its arithmetic libgcc's soft-float (ld_*);
//   - _Complex T is an aggregate { T, T }, * and / partly libgcc's
//     __mul?c3 / __div?c3 (c_*);
//   - &&label is a number, goto *e a switch over the numbered labels.
// What sigIL cannot express (inline asm, x87 long double) is an error.

#include "sigcc.h"

char *opt_sigil_prefix = "c.";

static FILE *out;
static FILE *fb;            // the current function's body
static char *fb_buf;
static size_t fb_len;
static FILE *ab;            // the current function's entry-block allocas
static char *ab_buf;
static size_t ab_len;
static FILE *tb;            // type definitions
static char *tb_buf;
static size_t tb_len;
static Obj *current_fn;
static int ntmp;
static int nlbl;
static bool term;           // the current block has its terminator
static int nvar;
static HashMap statics;     // names of file-local symbols (prefixed)

static char *gen_expr(Node *node);
static void gen_stmt(Node *node);
static char *gen_addr(Node *node);

// ── output ──────────────────────────────────────────────────────────────

static char *tmp(void) {
  return format("%%t%d", ++ntmp);
}

__attribute__((format(printf, 1, 2)))
static void emit(char *fmt, ...) {
  if (term) {
    // code after a terminator: an unreachable block of its own
    fprintf(fb, "@d%d:\n", ++nlbl);
    term = false;
  }
  va_list ap;
  va_start(ap, fmt);
  fprintf(fb, "    ");
  vfprintf(fb, fmt, ap);
  fprintf(fb, "\n");
  va_end(ap);
}

static char *new_label(void) {
  return format("L%d", ++nlbl);
}

// chibicc's labels (.L..12) as sigil block names
static char *lbl(char *name) {
  char *s = format("C%s", name);
  for (char *p = s; *p; p++)
    if (!isalnum((unsigned char)*p) && *p != '_')
      *p = '_';
  return s;
}

static void label(char *name) {
  if (!term)
    fprintf(fb, "    jmp @%s\n", name);
  fprintf(fb, "@%s:\n", name);
  term = false;
}

static void jmp(char *name) {
  emit("jmp @%s", name);
  term = true;
}

static void br(char *cond, char *t, char *f) {
  emit("jnz %s, @%s, @%s", cond, t, f);
  term = true;
}

// a symbol name for sigil: file-local ones get the prefix
static char *gsym(char *name) {
  char *s = strdup(name);
  for (char *p = s; *p; p++)
    if (!isalnum((unsigned char)*p) && *p != '_' && *p != '.')
      *p = '_';
  if (name[0] == '.' || hashmap_get(&statics, name))
    return format("%s%s", opt_sigil_prefix, s[0] == '.' ? s + 1 : s);
  return s;
}

// ── types ───────────────────────────────────────────────────────────────

// long double, where it is IEEE binary128 (arm64, rv64), is an aggregate
// { f128 }: its value is its address, the ABIs pass it in one SIMD
// register (arm64) or two GPRs (rv64), and its arithmetic is libgcc's
// soft-float (ld_* below)
static bool is_ld(Type *ty) {
  return ty->kind == TY_LDOUBLE && target_ldbl128;
}

static bool is_agg(Type *ty) {
  return ty->kind == TY_STRUCT || ty->kind == TY_UNION || is_ld(ty) ||
         ty->kind == TY_COMPLEX;
}

static bool is_cplx(Type *ty) {
  return ty->kind == TY_COMPLEX;
}

// a value's address stands for it: aggregates, arrays, functions
static bool by_addr(Type *ty) {
  return is_agg(ty) || ty->kind == TY_ARRAY || ty->kind == TY_FUNC || ty->kind == TY_VLA;
}

static bool is_ptrish(Type *ty) {
  return ty->kind == TY_PTR || by_addr(ty);
}

static noreturn void unsupported(Token *tok, char *what) {
  if (tok)
    error_tok(tok, "sigcc: %s is not supported by the sigIL backend", what);
  error("sigcc: %s is not supported by the sigIL backend", what);
}

// the sigil type of a scalar value
static char *vty(Type *ty) {
  switch (ty->kind) {
  case TY_VOID: return "void";
  case TY_BOOL: return "u8";
  case TY_CHAR: return ty->is_unsigned ? "u8" : "i8";
  case TY_SHORT: return ty->is_unsigned ? "u16" : "i16";
  case TY_INT: return ty->is_unsigned ? "u32" : "i32";
  case TY_ENUM:
    if (ty->size == 8)
      return ty->is_unsigned ? "u64" : "i64";
    return ty->is_unsigned ? "u32" : "i32";
  case TY_LONG: return ty->is_unsigned ? "u64" : "i64";
  case TY_INT128: return ty->is_unsigned ? "u128" : "i128";
  case TY_FLOAT: return "f32";
  case TY_DOUBLE: return "f64";
  case TY_LDOUBLE: unsupported(ty->name, "long double on this target (x87)");
  default: return "ptr(u8)";
  }
}

typedef struct AggName AggName;
struct AggName {
  AggName *next;
  void *key;
  char *name;
};
static AggName *agg_names;
static int nagg;

static char *agg_type(Type *ty);

// a field's sigil type, or NULL when it has none
static char *fty(Type *ty) {
  switch (ty->kind) {
  case TY_ARRAY: {
    char *e = fty(ty->base);
    if (!e || ty->array_len <= 0)
      return NULL;
    return format("[%s x %d]", e, ty->array_len);
  }
  case TY_STRUCT:
  case TY_UNION:
    return agg_type(ty);
  case TY_LDOUBLE:
    return target_ldbl128 ? "f128" : NULL;
  case TY_COMPLEX: {
    char *e = fty(ty->celem);
    return e ? format("[%s x 2]", e) : NULL;
  }
  case TY_VLA:
  case TY_FUNC:
  case TY_VOID:
    return NULL;
  default:
    return vty(ty);
  }
}

// is ty's alignment the one sigil gives its type (no aligned attribute)?
static bool natural_align(Type *ty) {
  if (ty->kind == TY_ARRAY)
    return ty->align == ty->base->align && natural_align(ty->base);
  if (ty->kind == TY_COMPLEX)
    return ty->align == ty->celem->align;
  if (ty->kind == TY_UNION || ty->kind == TY_STRUCT)
    return ty->align <= 8;
  return ty->align == ty->size;
}

// does a struct have the layout sigil gives its fields in order?
static bool natural_layout(Type *ty) {
  if (ty->kind != TY_STRUCT || ty->is_packed || ty->is_flexible || !ty->members)
    return false;
  int off = 0;
  int maxa = 1;
  for (Member *m = ty->members; m; m = m->next) {
    if (m->is_bitfield || !fty(m->ty) || !natural_align(m->ty))
      return false;
    int a = m->ty->align;
    off = align_to(off, a);
    if (off != m->offset)
      return false;
    off += m->ty->size;
    if (a > maxa)
      maxa = a;
  }
  return align_to(off, maxa) == ty->size && maxa == ty->align;
}

// ── how the C ABIs pass an aggregate ────────────────────────────────────
//
// sigil classifies an aggregate by its fields, so the type's fields have
// to say what the ABI says of the C type. For a struct laid out as C does
// its own fields do; vectors and unions need their class worked out.

static bool on(char *arch) {
  return !strcmp(target_arch, arch);
}

static bool has_vector(Type *ty) {
  if (ty->kind == TY_ARRAY)
    return has_vector(ty->base);
  if (ty->kind != TY_STRUCT && ty->kind != TY_UNION)
    return false;
  if (ty->is_vector)
    return true;
  for (Member *m = ty->members; m; m = m->next)
    if (has_vector(m->ty))
      return true;
  return false;
}

// the strictest alignment of ty's members themselves, no aligned attribute
static int member_align(Type *ty) {
  if (ty->kind == TY_ARRAY)
    return member_align(ty->base);
  if ((ty->kind != TY_STRUCT && ty->kind != TY_UNION) || ty->is_vector)
    return ty->align;
  int al = 1;
  if (!ty->is_packed)
    for (Member *m = ty->members; m; m = m->next)
      if (member_align(m->ty) > al)
        al = member_align(m->ty);
  return al;
}

// arm64: the number of members of a homogeneous aggregate of floats or
// short vectors, *base the sigil type of one; -1 if ty is none
static int homogeneous(Type *ty, char **base, bool *vec) {
  char *b = NULL;
  bool v = false;
  if (ty->kind == TY_ARRAY) {
    int n = homogeneous(ty->base, base, vec);
    return n < 0 || ty->array_len < 0 ? -1 : n * ty->array_len;
  }
  if (ty->kind == TY_COMPLEX) {
    int n = homogeneous(ty->celem, base, vec);
    return n < 0 ? -1 : 2 * n;
  }
  if (ty->kind == TY_FLOAT)
    b = "f32";
  else if (ty->kind == TY_DOUBLE)
    b = "f64";
  else if (is_ld(ty))
    b = "f128";
  else if (ty->is_vector && (ty->size == 8 || ty->size == 16)) {
    b = ty->size == 8 ? "f64" : "f128";
    v = true;
  }
  if (b) {
    if (*base && (strcmp(*base, b) || *vec != v))
      return -1;
    *base = b;
    *vec = v;
    return 1;
  }
  if ((ty->kind != TY_STRUCT && ty->kind != TY_UNION) || ty->is_vector)
    return -1;
  int n = 0;
  for (Member *m = ty->members; m; m = m->next) {
    int k = m->is_bitfield ? -1 : homogeneous(m->ty, base, vec);
    if (k < 0)
      return -1;
    if (ty->kind == TY_STRUCT)
      n += k;
    else if (k > n)
      n = k;
  }
  return n;
}

// amd64: the classes of the (at most two) eightbytes of ty, at off; SSEUP
// is the upper half of a 16-byte vector
enum { EB_NONE, EB_SSE, EB_SSEUP, EB_INT };

static void eb_merge(int *cls, int c) {
  if (*cls == EB_NONE || c == EB_INT)
    *cls = c;
  else if (*cls != c && *cls != EB_INT)
    *cls = EB_SSE;
}

static void eightbytes(Type *ty, int off, int cls[2]) {
  if (ty->kind == TY_ARRAY) {
    for (int i = 0; i < ty->array_len; i++)
      eightbytes(ty->base, off + i * ty->base->size, cls);
  } else if (ty->kind == TY_COMPLEX) {
    eightbytes(ty->celem, off, cls);
    eightbytes(ty->celem, off + ty->celem->size, cls);
  } else if (ty->is_vector && ty->size >= 8) {
    eb_merge(&cls[off / 8], EB_SSE);
    if (ty->size == 16)
      eb_merge(&cls[1], EB_SSEUP);
  } else if (ty->kind == TY_STRUCT || ty->kind == TY_UNION) {
    for (Member *m = ty->members; m; m = m->next) {
      if (m->is_bitfield) {
        if (!m->bit_width)
          continue;
        eb_merge(&cls[(off + m->offset + m->bit_offset / 8) / 8], EB_INT);
        eb_merge(&cls[(off + m->offset + (m->bit_offset + m->bit_width - 1) / 8) / 8], EB_INT);
      } else {
        eightbytes(m->ty, off + m->offset, cls);
      }
    }
  } else if (ty->size) {
    bool fp = ty->kind == TY_FLOAT || ty->kind == TY_DOUBLE;
    eb_merge(&cls[off / 8], fp ? EB_SSE : EB_INT);
    if (off / 8 != (off + ty->size - 1) / 8)
      eb_merge(&cls[1], EB_INT);
  }
}

// the fields that give ty its class, or NULL where opaque integers do
static char *abi_fields(Type *ty) {
  if (on("arm64")) {
    char *base = NULL;
    bool vec = false;
    int n = homogeneous(ty, &base, &vec);
    int size = !base ? 0 : !strcmp(base, "f32") ? 4 : !strcmp(base, "f64") ? 8 : 16;
    if (n >= 1 && n <= 4 && n * size == ty->size)
      return format("{ [%s x %d] }", base, n);
    if (ty->size == 16 && member_align(ty) == 16)
      return "align 16 { [i64 x 2] }"; // an even register pair
    return NULL;
  }
  if (on("rv64"))
    return ty->size == 16 && ty->align == 16 ? "align 16 { [i64 x 2] }" : NULL;
  if (!on("amd64"))
    return NULL;
  if (ty->size > 16)
    return ty->align >= 16 ? format("align %d { [i64 x %d] }", ty->align > 4096 ? 4096 : ty->align, ty->size / 8) : NULL;
  if (ty->is_packed || ty->align < 4)
    return NULL;
  int cls[2] = {EB_NONE, EB_NONE};
  eightbytes(ty, 0, cls);
  if (cls[0] == EB_SSE && cls[1] == EB_SSEUP)
    return "{ f128 }";
  char *def = ty->align >= 16 ? "align 16 {" : "{";
  for (int off = 0; off < ty->size; off += ty->align >= 8 ? 8 : 4) {
    bool sse = cls[off / 8] == EB_SSE || cls[off / 8] == EB_SSEUP;
    def = format("%s%s %s", def, off ? "," : "",
                 ty->align >= 8 ? (sse ? "f64" : "i64") : (sse ? "f32" : "i32"));
  }
  return format("%s }", def);
}

// the sigil name of a struct / union type (defined on first use)
static char *agg_type(Type *ty) {
  if (is_cplx(ty)) {
    // { re, im }: the C ABIs pass it as this homogeneous aggregate
    static char *made[3];
    int k = ty->celem->kind == TY_FLOAT ? 0 : ty->celem->kind == TY_DOUBLE ? 1 : 2;
    if (!made[k]) {
      char *e = fty(ty->celem);
      if (!e)
        unsupported(NULL, "a complex long double on this target");
      made[k] = format("@%sC%c", opt_sigil_prefix, "fdq"[k]);
      fprintf(tb, "type %s = { %s, %s };\n", made[k], e, e);
    }
    return made[k];
  }
  if (is_ld(ty)) {
    static char *ld;
    if (!ld) {
      ld = format("@%sLD", opt_sigil_prefix);
      fprintf(tb, "type %s = { f128 };\n", ld);
    }
    return ld;
  }
  void *key = ty->members ? (void *)ty->members : (void *)ty;
  for (AggName *a = agg_names; a; a = a->next)
    if (a->key == key)
      return a->name;
  AggName *a = calloc(1, sizeof(AggName));
  a->key = key;
  a->name = format("@%sT%d", opt_sigil_prefix, ++nagg);
  a->next = agg_names;
  agg_names = a;
  char *def;
  bool natural = natural_layout(ty) && !has_vector(ty);
  if (!natural && ty->members && !ty->is_flexible && ty->size > 0 &&
      (def = abi_fields(ty))) {
    // the fields say how it is passed
  } else if (natural) {
    char *buf;
    size_t len;
    FILE *f = open_memstream(&buf, &len);
    fprintf(f, "{ ");
    for (Member *m = ty->members; m; m = m->next)
      fprintf(f, "%s%s", fty(m->ty), m->next ? ", " : "");
    fprintf(f, " }");
    fclose(f);
    def = buf;
  } else {
    // bitfields, packed layouts, large unions: opaque storage of the
    // right size and alignment
    int al = ty->align >= 8 ? 8 : ty->align >= 4 ? 4 : ty->align >= 2 ? 2 : 1;
    char *unit = al == 8 ? "i64" : al == 4 ? "i32" : al == 2 ? "i16" : "u8";
    int n = ty->size / al;
    if (n <= 0)
      n = 1;
    def = format("{ [%s x %d] }", unit, n);
  }
  fprintf(tb, "type %s = %s;\n", a->name, def);
  return a->name;
}

// A struct or union of 1, 2, 4 or 8 bytes made only of integers and
// pointers travels as one i64, as clang lowers it: the amd64, arm64 and
// rv64 ABIs all pass and return it in one integer register (or one
// 8-byte stack slot), so this is the C ABI still, and in sigil it is a
// scalar, which never touches memory (sroa.c, mem.c) where an aggregate
// argument would be stored to a slot and read back.
static bool int_only(Type *ty) {
  if (is_flonum(ty) || ty->kind == TY_LDOUBLE || is_cplx(ty))
    return false;
  if (ty->kind == TY_ARRAY)
    return int_only(ty->base);
  if (ty->is_vector)
    // rv64 has vectors in integer registers, amd64 and arm64 only those
    // smaller than 8 bytes
    return on("rv64") || (ty->size < 8 && int_only(ty->members->ty));
  if (is_agg(ty)) {
    for (Member *m = ty->members; m; m = m->next)
      if (!int_only(m->ty))
        return false;
  }
  return true;
}

static bool coerced(Type *ty) {
  return is_agg(ty) && !ty->is_flexible && ty->members &&
         (ty->size == 1 || ty->size == 2 || ty->size == 4 || ty->size == 8) &&
         int_only(ty);
}

// the type of a parameter, argument or return value
static char *aty(Type *ty) {
  if (coerced(ty))
    return "i64";
  if (is_agg(ty))
    return agg_type(ty);
  return vty(ty);
}

// ── values ──────────────────────────────────────────────────────────────

static char *bitcast(char *v, char *from, char *to) {
  char *t = tmp();
  emit("%s = bitcast %s %s to %s", t, from, v, to);
  return t;
}

static char *typed_ptr(char *addr, char *t) {
  return bitcast(addr, "ptr(u8)", format("ptr(%s)", t));
}

static char *offset_ptr(char *addr, long n) {
  if (n == 0)
    return addr;
  char *t = tmp();
  emit("%s = offset ptr(u8) %s, i64 %ld", t, addr, n);
  return t;
}

// the memory accesses being emitted may alias any type: sigIL `load any`
// / `store any`, which sigil's --strict-aliasing never separates from
// another access. Chunked struct copies (an i64 chunk may hold a
// pointer field) and accesses through a union member are such.
static int any_access;

// the loads, and the stores, being emitted are of a volatile object: sigIL
// `load volatile` / `store volatile`, which sigil keeps, each in its place
static int vol_load, vol_store;

static char *slot(char *t);
static void copy_mem(char *dst, char *src, int size, int align);

static bool is_wide(char *t) {
  return !strcmp(t, "i128") || !strcmp(t, "u128");
}

static char *load_as(char *addr, char *t) {
  if (vol_load && is_wide(t)) {
    // a volatile __int128 is read, and written, as two 64-bit halves
    char *s = slot(t);
    int l = vol_load, w = vol_store;
    vol_store = 0;
    copy_mem(s, addr, 16, 8);
    vol_load = 0;
    char *v = load_as(s, t);
    vol_load = l;
    vol_store = w;
    return v;
  }
  char *p = typed_ptr(addr, t);
  char *v = tmp();
  emit("%s = load %s%s%s, ptr(%s) %s", v, any_access ? "any " : "", vol_load ? "volatile " : "", t, t, p);
  return v;
}

static void store_as(char *addr, char *t, char *v) {
  if (vol_store && is_wide(t)) {
    char *s = slot(t);
    int l = vol_load, w = vol_store;
    vol_load = vol_store = 0;
    store_as(s, t, v);
    vol_store = w;
    copy_mem(addr, s, 16, 8);
    vol_load = l;
    return;
  }
  char *p = typed_ptr(addr, t);
  emit("store %s%s%s %s, ptr(%s) %s", any_access ? "any " : "", vol_store ? "volatile " : "", t, v, t, p);
}

// is this lvalue reached through a union member?
static bool in_union(Node *n) {
  for (; n && n->kind == ND_MEMBER; n = n->lhs)
    if (n->lhs->ty->kind == TY_UNION)
      return true;
  return false;
}

// copy size bytes from src to dst in the widest chunks the alignment allows
static void copy_mem(char *dst, char *src, int size, int align) {
  any_access++;
  int pos = 0;
  int widths[] = {8, 4, 2, 1};
  char *names[] = {"i64", "i32", "i16", "u8"};
  for (int w = 0; w < 4; w++) {
    if (widths[w] > align && widths[w] != 1)
      continue;
    while (size - pos >= widths[w]) {
      char *v = load_as(offset_ptr(src, pos), names[w]);
      store_as(offset_ptr(dst, pos), names[w], v);
      pos += widths[w];
    }
  }
  any_access--;
}

static void zero_mem(char *dst, int size, int align) {
  any_access++;
  int pos = 0;
  int widths[] = {8, 4, 2, 1};
  char *names[] = {"i64", "i32", "i16", "u8"};
  for (int w = 0; w < 4; w++) {
    if (widths[w] > align && widths[w] != 1)
      continue;
    while (size - pos >= widths[w]) {
      store_as(offset_ptr(dst, pos), names[w], "0");
      pos += widths[w];
    }
  }
  any_access--;
}

// a struct or small array copied a field at a time, at the fields' own
// types: each field is then a slice
// of its own for sigil's SROA (sroa.c), where chunks straddling fields
// would keep the whole local in memory. Anything else goes in chunks.
static int leaves(Type *ty) {
  if (is_agg(ty)) {
    int n = 0;
    for (Member *m = ty->members; m; m = m->next)
      n += leaves(m->ty);
    return n;
  }
  if (ty->kind == TY_ARRAY)
    return ty->array_len > 0 ? ty->array_len * leaves(ty->base) : 1;
  return 1;
}

// bytes the leaves cover; less than size means padding
static int leaf_bytes(Type *ty) {
  if (is_agg(ty)) {
    int n = 0;
    for (Member *m = ty->members; m; m = m->next)
      n += leaf_bytes(m->ty);
    return n;
  }
  if (ty->kind == TY_ARRAY && ty->array_len > 0)
    return ty->array_len * leaf_bytes(ty->base);
  return ty->size;
}

// padding is copied too, as gcc and clang do: programs read it back
// through another type (MallocBench gs keeps refs in a matrix's padding)
static bool fieldwise_shape(Type *ty) {
  if (is_agg(ty))
    return natural_layout(ty) && !ty->is_flexible && leaf_bytes(ty) == ty->size;
  if (ty->kind == TY_ARRAY)
    return ty->array_len > 0 && ty->array_len <= 8 && ty->base->kind != TY_VLA;
  return false;
}

// only where it costs no more accesses than chunks would (measured: more
// accesses per copy cost more than the splits they enable)
static bool fieldwise(Type *ty) {
  return fieldwise_shape(ty) && leaves(ty) <= (ty->size + 7) / 8;
}

static void copy_obj1(char *dst, char *src, Type *ty);

// a copy of a struct with volatile members reads and writes them as such
static void copy_obj(char *dst, char *src, Type *ty) {
  bool v = has_volatile(ty);
  vol_load += v;
  vol_store += v;
  copy_obj1(dst, src, ty);
  vol_load -= v;
  vol_store -= v;
}

static void copy_obj1(char *dst, char *src, Type *ty) {
  // its two parts as floats: as integers each would cross to a general
  // register and back once the copy's slot is gone
  if (is_cplx(ty) && !is_ld(ty->celem)) {
    copy_obj(dst, src, ty->celem);
    copy_obj(offset_ptr(dst, ty->celem->size), offset_ptr(src, ty->celem->size), ty->celem);
    return;
  }
  if (is_agg(ty) && fieldwise(ty)) {
    for (Member *m = ty->members; m; m = m->next)
      copy_obj(offset_ptr(dst, m->offset), offset_ptr(src, m->offset), m->ty);
    return;
  }
  if (ty->kind == TY_ARRAY && fieldwise(ty)) {
    for (int k = 0; k < ty->array_len; k++)
      copy_obj(offset_ptr(dst, k * ty->base->size), offset_ptr(src, k * ty->base->size), ty->base);
    return;
  }
  if (!by_addr(ty) && ty->kind != TY_LDOUBLE && ty->kind != TY_VOID) {
    char *t = vty(ty);
    store_as(dst, t, load_as(src, t));
    return;
  }
  copy_mem(dst, src, ty->size, ty->align);
}

static char *load(Type *ty, char *addr) {
  if (is_agg(ty) && ty->is_volatile) {
    // read here, once: its users see the copy
    char *s = slot(agg_type(ty));
    vol_load++;
    copy_obj(s, addr, unqualified(ty));
    vol_load--;
    return s;
  }
  if (by_addr(ty))
    return addr;
  vol_load += ty->is_volatile;
  char *v = load_as(addr, vty(ty));
  vol_load -= ty->is_volatile;
  return v;
}

static void store(Type *ty, char *addr, char *v) {
  vol_store += ty->is_volatile;
  if (is_agg(ty))
    copy_obj(addr, v, unqualified(ty));
  else
    store_as(addr, vty(ty), v);
  vol_store -= ty->is_volatile;
}

// a slot of the entry block holding one value of sigil type t
static char *slot(char *t) {
  char *m = format("%%s%d", ++ntmp);
  char *s = format("%%a%d", ntmp);
  fprintf(ab, "    %s = alloca %s\n", m, t);
  fprintf(ab, "    %s = bitcast ptr(%s) %s to ptr(u8)\n", s, t, m);
  return s;
}

static int int_size(Type *ty) {
  return ty->kind == TY_BOOL ? 1 : ty->size;
}

// an integer of type `from` as type `to`
static char *int_resize(char *v, Type *from, Type *to) {
  char *f = vty(from);
  char *t = vty(to);
  int sf = int_size(from);
  int st = int_size(to);
  if (!strcmp(f, t))
    return v;
  char *r = tmp();
  if (sf == st)
    emit("%s = bitcast %s %s to %s", r, f, v, t);
  else if (st > sf)
    emit("%s = %s %s %s to %s", r, from->is_unsigned || from->kind == TY_BOOL ? "zext" : "sext", f, v, t);
  else
    emit("%s = trunc %s %s to %s", r, f, v, t);
  return r;
}

// v != 0 as an i1
static char *ld_cmp(char *fn, char *a, char *b);
static char *ld_const(long double v);
static char *c_get(char *addr, Type *ty, int k);

static char *to_i1(char *v, Type *ty) {
  char *r = tmp();
  if (is_cplx(ty)) {
    // either part nonzero
    char *a = to_i1(c_get(v, ty, 0), ty->celem), *b = to_i1(c_get(v, ty, 1), ty->celem);
    emit("%s = or i1 %s, %s", r, a, b);
  } else if (is_ld(ty)) {
    emit("%s = cne i32 %s, 0", r, ld_cmp("__netf2", v, ld_const(0)));
  } else if (is_ptrish(ty)) {
    char *i = bitcast(v, "ptr(u8)", "i64");
    emit("%s = cne i64 %s, 0", r, i);
  } else if (ty->kind == TY_FLOAT || ty->kind == TY_DOUBLE) {
    emit("%s = cne %s %s, 0.0", r, vty(ty), v);
  } else {
    emit("%s = cne %s %s, 0", r, vty(ty), v);
  }
  return r;
}

static char *from_i1(char *c, Type *ty) {
  char *r = tmp();
  emit("%s = zext i1 %s to %s", r, c, vty(ty));
  return r;
}

static bool want_i1;   // gen_binary: a comparison's i1, not its int

static bool is_cmp(Node *node) {
  return node->kind == ND_EQ || node->kind == ND_NE || node->kind == ND_LT || node->kind == ND_LE;
}

static char *gen_binary(Node *node);

static char *cond_i1(Node *node) {
  if (is_cmp(node)) {
    want_i1 = true;
    return gen_binary(node);
  }
  return to_i1(gen_expr(node), node->ty);
}

static void br(char *cond, char *t, char *f);
static void label(char *name);
static char *new_label(void);

static int64_t cast_int_val(int64_t v, Type *ty) {
  if (ty->kind == TY_BOOL)
    return v != 0;
  switch (ty->size) {
  case 1: return ty->is_unsigned ? (int64_t)(uint8_t)v : (int64_t)(int8_t)v;
  case 2: return ty->is_unsigned ? (int64_t)(uint16_t)v : (int64_t)(int16_t)v;
  case 4: return ty->is_unsigned ? (int64_t)(uint32_t)v : (int64_t)(int32_t)v;
  default: return v;
  }
}

static bool try_eval_int(Node *n, int64_t *out) {
  int64_t l, r;
  if (!n || !n->ty || !is_integer(n->ty) || n->ty->kind == TY_INT128)
    return false;
  switch (n->kind) {
  case ND_NUM:
    *out = cast_int_val(n->val, n->ty);
    return true;
  case ND_CAST:
    if (!try_eval_int(n->lhs, &l))
      return false;
    *out = cast_int_val(l, n->ty);
    return true;
  case ND_NEG:
    if (!try_eval_int(n->lhs, &l))
      return false;
    *out = cast_int_val(-(uint64_t)l, n->ty);
    return true;
  case ND_NOT:
    if (!try_eval_int(n->lhs, &l))
      return false;
    *out = l == 0 ? 1 : 0;
    return true;
  case ND_BITNOT:
    if (!try_eval_int(n->lhs, &l))
      return false;
    *out = cast_int_val(~(uint64_t)l, n->ty);
    return true;
  case ND_LOGAND:
    if (!try_eval_int(n->lhs, &l))
      return false;
    if (!l) {
      *out = 0;
      return true;
    }
    if (!try_eval_int(n->rhs, &r))
      return false;
    *out = r != 0 ? 1 : 0;
    return true;
  case ND_LOGOR:
    if (!try_eval_int(n->lhs, &l))
      return false;
    if (l) {
      *out = 1;
      return true;
    }
    if (!try_eval_int(n->rhs, &r))
      return false;
    *out = r != 0 ? 1 : 0;
    return true;
  case ND_COND:
    if (!try_eval_int(n->cond, &l))
      return false;
    return try_eval_int(l ? n->then : n->els, out);
  case ND_ADD: case ND_SUB: case ND_MUL:
  case ND_BITAND: case ND_BITOR: case ND_BITXOR:
  case ND_SHL: case ND_SHR: case ND_DIV: case ND_MOD:
  case ND_EQ: case ND_NE: case ND_LT: case ND_LE:
    if (!try_eval_int(n->lhs, &l) || !try_eval_int(n->rhs, &r))
      return false;
    switch (n->kind) {
    case ND_ADD: *out = cast_int_val((uint64_t)l + (uint64_t)r, n->ty); return true;
    case ND_SUB: *out = cast_int_val((uint64_t)l - (uint64_t)r, n->ty); return true;
    case ND_MUL: *out = cast_int_val((uint64_t)l * (uint64_t)r, n->ty); return true;
    case ND_BITAND: *out = cast_int_val((uint64_t)l & (uint64_t)r, n->ty); return true;
    case ND_BITOR: *out = cast_int_val((uint64_t)l | (uint64_t)r, n->ty); return true;
    case ND_BITXOR: *out = cast_int_val((uint64_t)l ^ (uint64_t)r, n->ty); return true;
    case ND_SHL:
      if (r < 0 || r >= n->ty->size * 8) return false;
      *out = cast_int_val((uint64_t)l << r, n->ty);
      return true;
    case ND_SHR:
      if (r < 0 || r >= n->ty->size * 8) return false;
      *out = n->ty->is_unsigned
        ? cast_int_val((uint64_t)cast_int_val(l, n->ty) >> r, n->ty)
        : cast_int_val(l >> r, n->ty);
      return true;
    case ND_DIV:
      if (r == 0 || (!n->ty->is_unsigned && l == INT64_MIN && r == -1)) return false;
      if (n->ty->is_unsigned)
        *out = cast_int_val((uint64_t)(n->ty->size <= 4 ? (uint32_t)l : (uint64_t)l) /
                            (uint64_t)(n->ty->size <= 4 ? (uint32_t)r : (uint64_t)r), n->ty);
      else
        *out = cast_int_val(l / r, n->ty);
      return true;
    case ND_MOD:
      if (r == 0 || (!n->ty->is_unsigned && l == INT64_MIN && r == -1)) return false;
      if (n->ty->is_unsigned)
        *out = cast_int_val((uint64_t)(n->ty->size <= 4 ? (uint32_t)l : (uint64_t)l) %
                            (uint64_t)(n->ty->size <= 4 ? (uint32_t)r : (uint64_t)r), n->ty);
      else
        *out = cast_int_val(l % r, n->ty);
      return true;
    case ND_EQ: *out = (l == r) ? 1 : 0; return true;
    case ND_NE: *out = (l != r) ? 1 : 0; return true;
    case ND_LT:
      *out = n->lhs->ty->is_unsigned
        ? (((uint64_t)(n->lhs->ty->size <= 4 ? (uint32_t)l : (uint64_t)l)) <
           ((uint64_t)(n->lhs->ty->size <= 4 ? (uint32_t)r : (uint64_t)r)) ? 1 : 0)
        : (l < r ? 1 : 0);
      return true;
    case ND_LE:
      *out = n->lhs->ty->is_unsigned
        ? (((uint64_t)(n->lhs->ty->size <= 4 ? (uint32_t)l : (uint64_t)l)) <=
           ((uint64_t)(n->lhs->ty->size <= 4 ? (uint32_t)r : (uint64_t)r)) ? 1 : 0)
        : (l <= r ? 1 : 0);
      return true;
    }
    return false;
  default:
    return false;
  }
}

static bool has_label(Node *n) {
  for (; n; n = n->next) {
    if (n->kind == ND_LABEL || n->kind == ND_CASE)
      return true;
    if (has_label(n->body) || has_label(n->then) || has_label(n->els) ||
        has_label(n->init) || has_label(n->inc) || has_label(n->lhs) ||
        has_label(n->rhs) || has_label(n->cond))
      return true;
  }
  return false;
}

// branch on a condition: && || ! and comparisons as jumps, with no 0 / 1
// value made of them
static void gen_cond(Node *node, char *t, char *f) {
  int64_t cv;
  if (try_eval_int(node, &cv)) {
    jmp(cv ? t : f);
    return;
  }
  switch (node->kind) {
  case ND_LOGAND: {
    char *mid = new_label();
    gen_cond(node->lhs, mid, f);
    label(mid);
    gen_cond(node->rhs, t, f);
    return;
  }
  case ND_LOGOR: {
    char *mid = new_label();
    gen_cond(node->lhs, t, mid);
    label(mid);
    gen_cond(node->rhs, t, f);
    return;
  }
  case ND_NOT:
    gen_cond(node->lhs, f, t);
    return;
  case ND_COMMA:
    gen_expr(node->lhs);
    gen_cond(node->rhs, t, f);
    return;
  case ND_CAST: {
    // a cast that keeps every value's truth: to bool, or an integer
    // widened (a comparison's int, an inlined predicate's result)
    Type *from = node->lhs->ty, *to = node->ty;
    if (is_integer(from) && is_integer(to) &&
        (to->kind == TY_BOOL || to->size >= from->size)) {
      gen_cond(node->lhs, t, f);
      return;
    }
    break;
  }
  case ND_STMT_EXPR: {
    Node *last = node->body;
    while (last && last->next)
      last = last->next;
    if (!last || last->kind != ND_EXPR_STMT)
      break;
    for (Node *n = node->body; n != last; n = n->next)
      gen_stmt(n);
    gen_cond(last->lhs, t, f);
    return;
  }
  default:
    break;
  }
  br(cond_i1(node), t, f);
}

static char *ld_arith(char *fn, char *a, char *b);
static char *ld_const(long double v);
static char *conv(char *v, Type *from, Type *to);
static char *float_const(Type *ty, long double fv);

// ── complex: { re, im } in memory, by address ──────────────────────────

// part k (0 re, 1 im) of the complex at addr, as a value of its type
static char *c_get(char *addr, Type *ty, int k) {
  Type *e = ty->celem;
  char *a = offset_ptr(addr, k * e->size);
  return is_ld(e) ? a : load_as(a, vty(e));
}

static void c_set(char *addr, Type *ty, int k, char *v) {
  Type *e = ty->celem;
  char *a = offset_ptr(addr, k * e->size);
  if (is_ld(e))
    copy_obj(a, v, e);
  else
    store_as(a, vty(e), v);
}

// a fresh complex of type ty from its parts
static char *c_make(Type *ty, char *re, char *im) {
  char *s = slot(agg_type(ty));
  c_set(s, ty, 0, re);
  c_set(s, ty, 1, im);
  return s;
}

// x op y on parts of type e (ND_ADD, ND_SUB, ND_MUL)
static char *c_op(NodeKind k, Type *e, char *x, char *y) {
  if (is_ld(e))
    return ld_arith(k == ND_ADD ? "__addtf3" : k == ND_SUB ? "__subtf3" : "__multf3", x, y);
  char *t = tmp();
  emit("%s = %s %s %s, %s", t, k == ND_ADD ? "add" : k == ND_SUB ? "sub" : "mul", vty(e), x, y);
  return t;
}

// -x: the sign bit flipped (0 - x would make -0 of 0), also for a complex
// part
static char *c_neg(Type *e, char *x) {
  if (is_ld(e))
    return ld_arith("__negtf2", x, NULL);
  // sigIL's float neg flips the sign bit (fneg, xorpd with -0.0): a
  // single instruction, so a ?: with it still if-converts
  char *t = tmp();
  emit("%s = neg %s %s", t, e->kind == TY_DOUBLE ? "f64" : "f32", x);
  return t;
}

// libgcc's routine name for a complex multiply / divide: __muldc3, ...
static char *c_rt(char *op, Type *e) {
  return format("__%s%cc3", op, e->kind == TY_FLOAT ? 's' : e->kind == TY_DOUBLE ? 'd' : 't');
}

// a call of __mul?c3 / __div?c3(a, b, c, d): (a + bi) op (c + di)
static char *c_call(char *fn, Type *ty, char *a, char *b, char *c, char *d) {
  Type *e = ty->celem;
  char *ct = agg_type(ty);
  char *vals[] = {a, b, c, d};
  char *list = "";
  for (int i = 0; i < 4; i++) {
    char *v = vals[i];
    if (is_ld(e)) {
      char *ldt = agg_type(e);
      v = format("%s %s", ldt, bitcast(v, "ptr(u8)", format("ptr(%s)", ldt)));
    } else {
      v = format("%s %s", vty(e), v);
    }
    list = format("%s%s%s", list, i ? ", " : "", v);
  }
  char *t = tmp();
  emit("%s = call %s @%s(%s)", t, ct, fn, list);
  return bitcast(t, format("ptr(%s)", ct), "ptr(u8)");
}

// x != x: a NaN part
static char *c_isnan(Type *e, char *x) {
  char *t = tmp();
  emit("%s = cne %s %s, %s", t, vty(e), x, x);
  return t;
}

// complex l op r, both of type ty
static char *c_binary(NodeKind k, Type *ty, char *l, char *r, bool i1, Type *rty) {
  Type *e = ty->celem;
  char *a = c_get(l, ty, 0), *b = c_get(l, ty, 1);
  char *c = c_get(r, ty, 0), *d = c_get(r, ty, 1);
  switch (k) {
  case ND_ADD:
  case ND_SUB:
    return c_make(ty, c_op(k, e, a, c), c_op(k, e, b, d));
  case ND_MUL: {
    // clang's way: the textbook product, and libgcc's C99 Annex G
    // routine only when both its parts are NaN
    char *re = c_op(ND_SUB, e, c_op(ND_MUL, e, a, c), c_op(ND_MUL, e, b, d));
    char *im = c_op(ND_ADD, e, c_op(ND_MUL, e, a, d), c_op(ND_MUL, e, b, c));
    if (is_ld(e))
      return c_call(c_rt("mul", e), ty, a, b, c, d);
    char *s = c_make(ty, re, im);
    char *both = tmp();
    emit("%s = and i1 %s, %s", both, c_isnan(e, re), c_isnan(e, im));
    char *slow = new_label(), *done = new_label();
    br(both, slow, done);
    label(slow);
    copy_obj(s, c_call(c_rt("mul", e), ty, a, b, c, d), ty);
    jmp(done);
    label(done);
    return s;
  }
  case ND_DIV:
    return c_call(c_rt("div", e), ty, a, b, c, d);
  case ND_EQ:
  case ND_NE: {
    char *t1 = tmp(), *t2 = tmp(), *t = tmp();
    if (is_ld(e)) {
      char *x = ld_cmp("__eqtf2", a, c), *y = ld_cmp("__eqtf2", b, d);
      emit("%s = ceq i32 %s, 0", t1, x);
      emit("%s = ceq i32 %s, 0", t2, y);
    } else {
      emit("%s = ceq %s %s, %s", t1, vty(e), a, c);
      emit("%s = ceq %s %s, %s", t2, vty(e), b, d);
    }
    emit("%s = and i1 %s, %s", t, t1, t2);
    if (k == ND_NE) {
      char *n = tmp();
      emit("%s = xor i1 %s, 1", n, t);
      t = n;
    }
    return i1 ? t : from_i1(t, rty);
  }
  default:
    unsupported(NULL, "this operation on a complex value");
  }
}

// ── long double: libgcc's binary128 soft-float ─────────────────────────

// a call of a libgcc routine; args are long double addresses or, with
// their sigil types spelled, scalars ("f64 %t1")
static char *ld_callv(char *ret, char *fn, int n, char **args) {
  char *ldt = agg_type(ty_ldouble);
  char *list = "";
  for (int i = 0; i < n; i++) {
    char *a = args[i];
    if (a[0] == '%' || a[0] == '@')
      a = format("%s %s", ldt, bitcast(a, "ptr(u8)", format("ptr(%s)", ldt)));
    list = format("%s%s%s", list, i ? ", " : "", a);
  }
  char *t = tmp();
  bool agg = !strcmp(ret, "LD");
  emit("%s = call %s @%s(%s)", t, agg ? ldt : ret, fn, list);
  return agg ? bitcast(t, format("ptr(%s)", ldt), "ptr(u8)") : t;
}

static char *ld_arith(char *fn, char *a, char *b) {
  char *args[] = {a, b};
  return ld_callv("LD", fn, b ? 2 : 1, args);
}

// libgcc's comparison routines: an i32 to compare with 0
static char *ld_cmp(char *fn, char *a, char *b) {
  char *args[] = {a, b};
  return ld_callv("i32", fn, 2, args);
}

// v as the target's IEEE binary128 bytes (little-endian), the same on every
// host: a binary128 host copies it, an x87 host (64-bit significand, the
// same exponent bias) widens it exactly, any other host goes through double
void ldbl_binary128(long double v, unsigned char b[16]) {
  memset(b, 0, 16);
#if __LDBL_MANT_DIG__ == 113
  memcpy(b, &v, 16);
#elif __LDBL_MANT_DIG__ == 64
  unsigned char x[16] = {0};
  memcpy(x, &v, 10);
  uint64_t man, hi, lo;
  memcpy(&man, x, 8);
  uint64_t se = (uint64_t)x[8] | (uint64_t)x[9] << 8;
  uint64_t sign = se >> 15, exp = se & 0x7fff;
  if (exp && exp != 0x7fff && !(man >> 63))
    exp = 0, man = 0; // unnormal: not produced by arithmetic
  // a denormal (exp 0) has the same value as a binary128 subnormal: the same
  // minimum exponent, and its integer bit is 0 like the dropped one
  uint64_t frac = man << 1; // drop the explicit integer bit
  hi = sign << 63 | exp << 48 | frac >> 16;
  lo = frac << 48;
  memcpy(b, &lo, 8);
  memcpy(b + 8, &hi, 8);
#else
  union { double d; uint64_t u; } u = {(double)v};
  uint64_t sign = u.u >> 63, exp = (u.u >> 52) & 0x7ff, man = u.u & ((1ull << 52) - 1);
  uint64_t hi = 0, lo = 0;
  if (exp == 0x7ff)
    hi = 0x7fffull << 48 | man >> 4, lo = man << 60;
  else if (exp || man) {
    int e = (int)exp - 1023;
    if (!exp) { // subnormal: normalize
      e = -1022;
      while (!(man & (1ull << 52))) { man <<= 1; e--; }
      man &= (1ull << 52) - 1;
    }
    hi = (uint64_t)(e + 16383) << 48 | man >> 4;
    lo = man << 60;
  }
  hi |= sign << 63;
  memcpy(b, &lo, 8);
  memcpy(b + 8, &hi, 8);
#endif
}

// a long double constant: 16 bytes of read-only data, by address
static char *ld_const(long double v) {
  static int n;
  unsigned char b[16];
  ldbl_binary128(v, b);
  char *name = format("@%sLDc%d", opt_sigil_prefix, ++n);
  fprintf(tb, "static data %s = {", name);
  for (int i = 0; i < 16; i++)
    fprintf(tb, "%s b %d", i ? "," : "", b[i]);
  fprintf(tb, " }\n");
  char *t = tmp();
  emit("%s = bitcast ptr(u8) %s to ptr(u8)", t, name);
  return t;
}

// a value of type from, converted to / from long double
static char *ld_conv(char *v, Type *from, Type *to) {
  if (is_ld(from) && is_ld(to))
    return v;
  if (is_ld(to)) {
    char *a;
    char *fn;
    if (from->kind == TY_FLOAT) {
      a = format("f32 %s", v), fn = "__extendsftf2";
    } else if (from->kind == TY_DOUBLE) {
      a = format("f64 %s", v), fn = "__extenddftf2";
    } else if (is_ptrish(from)) {
      unsupported(NULL, "a pointer converted to a long double");
    } else if (from->size == 8 || from->kind == TY_INT128) {
      if (from->kind == TY_INT128)
        unsupported(NULL, "an __int128 converted to a long double");
      a = format("%s %s", from->is_unsigned ? "u64" : "i64", int_resize(v, from, from->is_unsigned ? ty_ulong : ty_long));
      fn = from->is_unsigned ? "__floatunditf" : "__floatditf";
    } else {
      bool u = from->is_unsigned && from->size == 4;
      a = format("%s %s", u ? "u32" : "i32", int_resize(v, from, u ? ty_uint : ty_int));
      fn = u ? "__floatunsitf" : "__floatsitf";
    }
    char *args[] = {a};
    return ld_callv("LD", fn, 1, args);
  }
  // from long double
  char *args[] = {v};
  if (to->kind == TY_BOOL)
    return from_i1(to_i1(v, from), to);
  if (to->kind == TY_FLOAT)
    return ld_callv("f32", "__trunctfsf2", 1, args);
  if (to->kind == TY_DOUBLE)
    return ld_callv("f64", "__trunctfdf2", 1, args);
  if (is_ptrish(to) || to->kind == TY_INT128)
    unsupported(NULL, "a long double converted to a pointer or an __int128");
  if (to->size == 8) {
    char *r = ld_callv(to->is_unsigned ? "u64" : "i64", to->is_unsigned ? "__fixunstfdi" : "__fixtfdi", 1, args);
    return int_resize(r, to->is_unsigned ? ty_ulong : ty_long, to);
  }
  bool u = to->is_unsigned && to->size == 4;
  char *r = ld_callv(u ? "u32" : "i32", u ? "__fixunstfsi" : "__fixtfsi", 1, args);
  return int_resize(r, u ? ty_uint : ty_int, to);
}

static char *conv(char *v, Type *from, Type *to) {
  if (to->kind == TY_VOID)
    return NULL;
  if (is_cplx(from) || is_cplx(to)) {
    if (to->kind == TY_BOOL)
      return from_i1(to_i1(v, from), to);
    if (is_cplx(from) && is_cplx(to)) {
      if (from->celem->kind == to->celem->kind)
        return v;
      return c_make(to, conv(c_get(v, from, 0), from->celem, to->celem),
                    conv(c_get(v, from, 1), from->celem, to->celem));
    }
    if (is_cplx(to)) {
      Type *e = to->celem;
      char *zero = is_ld(e) ? ld_const(0) : float_const(e, 0);
      return c_make(to, conv(v, from, e), zero);
    }
    return conv(c_get(v, from, 0), from->celem, to); // the real part
  }
  if ((is_ld(from) || is_ld(to)) && !(is_agg(from) && !is_ld(from)) && !(is_agg(to) && !is_ld(to)))
    return ld_conv(v, from, to);
  if (to->kind == TY_BOOL)
    return from_i1(to_i1(v, from), to);
  bool fp = is_ptrish(from), tp = is_ptrish(to);
  bool ff = is_flonum(from), tf = is_flonum(to);
  if (fp && tp)
    return v;
  if (by_addr(to) || by_addr(from))
    return v;
  if (fp) {
    char *i = bitcast(v, "ptr(u8)", "u64");
    return int_resize(i, ty_ulong, to);
  }
  if (tp) {
    if (ff)
      unsupported(NULL, "a float converted to a pointer");
    char *i = int_resize(v, from, from->is_unsigned ? ty_ulong : ty_long);
    return bitcast(i, vty(from->is_unsigned ? ty_ulong : ty_long), "ptr(u8)");
  }
  if (!ff && !tf)
    return int_resize(v, from, to);
  char *r = tmp();
  if (!ff && tf) {
    emit("%s = %s %s %s to %s", r, from->is_unsigned || from->kind == TY_BOOL ? "uitofp" : "sitofp", vty(from), v, vty(to));
    return r;
  }
  if (ff && !tf) {
    emit("%s = %s %s %s to %s", r, to->is_unsigned ? "fptoui" : "fptosi", vty(from), v, vty(to));
    return r;
  }
  if (from->kind == to->kind)
    return v;
  emit("%s = %s %s %s to %s", r, from->kind == TY_FLOAT ? "fext" : "ftrunc", vty(from), v, vty(to));
  return r;
}

// a float constant, exactly: its bits reinterpreted
static char *float_const(Type *ty, long double fv) {
  char *i = tmp();
  if (ty->kind == TY_FLOAT) {
    union { float f; uint32_t u; } u = {(float)fv};
    emit("%s = copy u32 %u", i, u.u);
    return bitcast(i, "u32", "f32");
  }
  union { double f; uint64_t u; } u = {(double)fv};
  emit("%s = copy u64 %lu", i, (unsigned long)u.u);
  return bitcast(i, "u64", "f64");
}

// fields as scalars: a natural layout of scalar members
static bool scalar_fields(Type *ty) {
  if (!natural_layout(ty))
    return false;
  for (Member *m = ty->members; m; m = m->next)
    if (by_addr(m->ty))
      return false;
  return true;
}

static Type *chunk_ty(int size) {
  return size == 1 ? ty_uchar : size == 2 ? ty_ushort : size == 4 ? ty_uint : ty_ulong;
}

// the i64 of a coerced value at addr: each field in its place, or the
// bytes in one load
static char *pack(Type *ty, char *addr) {
  if (scalar_fields(ty)) {
    char *acc = NULL;
    for (Member *m = ty->members; m; m = m->next) {
      char *f = load(m->ty, offset_ptr(addr, m->offset));
      // zero-extended: a signed field's sign must not reach the next one
      if (is_integer(m->ty) && m->ty->kind != TY_BOOL && m->ty->size < 8)
        f = int_resize(int_resize(f, m->ty, chunk_ty(m->ty->size)), chunk_ty(m->ty->size), ty_ulong);
      else
        f = conv(f, m->ty, ty_ulong);
      if (m->offset) {
        char *t = tmp();
        emit("%s = shl u64 %s, %d", t, f, m->offset * 8);
        f = t;
      }
      if (acc) {
        char *t = tmp();
        emit("%s = or u64 %s, %s", t, acc, f);
        f = t;
      }
      acc = f;
    }
    return bitcast(acc, "u64", "i64");
  }
  Type *ct = chunk_ty(ty->size);
  any_access++;
  char *v = load_as(addr, vty(ct));
  any_access--;
  return bitcast(int_resize(v, ct, ty_ulong), "u64", "i64");
}

// a coerced i64 v into the storage at addr
static void unpack(Type *ty, char *addr, char *v) {
  char *u = bitcast(v, "i64", "u64");
  if (scalar_fields(ty)) {
    for (Member *m = ty->members; m; m = m->next) {
      char *f = u;
      if (m->offset) {
        f = tmp();
        emit("%s = shr u64 %s, %d", f, u, m->offset * 8);
      }
      store(m->ty, offset_ptr(addr, m->offset), conv(f, ty_ulong, m->ty));
    }
    return;
  }
  Type *ct = chunk_ty(ty->size);
  any_access++;
  store_as(addr, vty(ct), int_resize(u, ty_ulong, ct));
  any_access--;
}

// zeroing, a field at a time like copy_obj
static void zero_obj1(char *dst, Type *ty);

static void zero_obj(char *dst, Type *ty) {
  bool v = has_volatile(ty);
  vol_store += v;
  zero_obj1(dst, ty);
  vol_store -= v;
}

static void zero_obj1(char *dst, Type *ty) {
  if (is_agg(ty) && fieldwise(ty)) {
    for (Member *m = ty->members; m; m = m->next)
      zero_obj(offset_ptr(dst, m->offset), m->ty);
    return;
  }
  if (ty->kind == TY_ARRAY && fieldwise(ty)) {
    for (int k = 0; k < ty->array_len; k++)
      zero_obj(offset_ptr(dst, k * ty->base->size), ty->base);
    return;
  }
  if (is_flonum(ty) && !is_ld(ty)) {
    store_as(dst, vty(ty), float_const(ty, 0));
    return;
  }
  if (is_ptrish(ty) && !by_addr(ty)) {
    store_as(dst, "ptr(u8)", bitcast("0", "i64", "ptr(u8)"));
    return;
  }
  if (!by_addr(ty) && ty->kind != TY_LDOUBLE && ty->kind != TY_VOID) {
    store_as(dst, vty(ty), "0");
    return;
  }
  zero_mem(dst, ty->size, ty->align);
}

// ── bitfields ───────────────────────────────────────────────────────────

static char *bitfield_load(Member *mem, char *addr) {
  char *t = vty(mem->ty);
  char *v = load_as(addr, t);
  int bits = mem->ty->size * 8;
  int off = mem->bit_offset, w = mem->bit_width;
  // in the field's own width: an unsigned one is a shift and a mask, a
  // signed one a shift up to the top and an arithmetic one down
  if (mem->ty->is_unsigned || mem->ty->kind == TY_BOOL) {
    if (off) {
      char *s = tmp();
      emit("%s = shr %s %s, %d", s, t, v, off);
      v = s;
    }
    if (off + w < bits) {
      char *m = tmp();
      emit("%s = and %s %s, %lu", m, t, v, w >= 64 ? ~0UL : (1UL << w) - 1);
      v = m;
    }
    return v;
  }
  if (bits - w - off) {
    char *s = tmp();
    emit("%s = shl %s %s, %d", s, t, v, bits - w - off);
    v = s;
  }
  if (bits - w) {
    char *s = tmp();
    emit("%s = sar %s %s, %d", s, t, v, bits - w);
    v = s;
  }
  return v;
}

static void bitfield_store(Member *mem, char *addr, char *v, Type *vt) {
  char *t = vty(mem->ty);
  char *nv = int_resize(conv(v, vt, mem->ty), mem->ty, ty_ulong);
  unsigned long mask = (mem->bit_width >= 64 ? ~0UL : ((1UL << mem->bit_width) - 1)) << mem->bit_offset;
  char *a = tmp();
  emit("%s = shl u64 %s, %d", a, nv, mem->bit_offset);
  char *b = tmp();
  emit("%s = and u64 %s, %lu", b, a, mask);
  char *old = int_resize(load_as(addr, t), mem->ty, ty_ulong);
  char *c = tmp();
  emit("%s = and u64 %s, %lu", c, old, ~mask);
  char *d = tmp();
  emit("%s = or u64 %s, %s", d, c, b);
  store_as(addr, t, int_resize(d, ty_ulong, mem->ty));
}

// ── addresses ───────────────────────────────────────────────────────────

static char *var_addr(Obj *var) {
  if (var->is_local)
    return format("%%v%d", var->offset);
  // thread-locals too: sigil picks local-exec or initial-exec TLS from
  // the `thread` declaration (sigil_codegen)
  char *t = tmp();
  emit("%s = addr @%s", t, gsym(var->name));
  return t;
}

static char *gen_addr(Node *node) {
  switch (node->kind) {
  case ND_REAL:
  case ND_IMAG:
    return offset_ptr(gen_addr(node->lhs), node->kind == ND_IMAG ? node->ty->size : 0);
  case ND_VAR:
    if (node->var->ty->kind == TY_VLA)
      return load_as(var_addr(node->var), "ptr(u8)");
    return var_addr(node->var);
  case ND_DEREF:
    return gen_expr(node->lhs);
  case ND_COMMA:
    gen_expr(node->lhs);
    return gen_addr(node->rhs);
  case ND_MEMBER:
    return offset_ptr(gen_addr(node->lhs), node->member->offset);
  case ND_FUNCALL:
  case ND_ASSIGN:
  case ND_COND:
  case ND_STMT_EXPR:
    if (is_agg(node->ty))
      return gen_expr(node);
    break;
  case ND_VLA_PTR:
    return var_addr(node->var);
  default:
    break;
  }
  error_tok(node->tok, "not an lvalue");
}

// ── calls ───────────────────────────────────────────────────────────────

// a function whose calls never return: declared _Noreturn, or one of
// the C library's (glibc's headers drop __attribute__((noreturn)) for a
// compiler that is not GCC)
static bool noreturn_fn(Obj *fn) {
  static char *libc[] = {"__assert_fail", "__assert_perror_fail", "abort",
                         "exit", "_exit", "_Exit", "quick_exit", "longjmp",
                         "siglongjmp", "__stack_chk_fail", "pthread_exit", 0};
  if (fn->ty->kind != TY_FUNC)
    return false;
  if (fn->is_noreturn)
    return true;
  for (char **p = libc; *p; p++)
    if (!strcmp(fn->name, *p))
      return true;
  return false;
}

static bool plain_scalar(Type *t) {
  return is_integer(t) || t->kind == TY_FLOAT || t->kind == TY_DOUBLE || t->kind == TY_PTR;
}

static bool same_ret(Type *a, Type *b) {
  if (a->kind == TY_VOID || b->kind == TY_VOID)
    return a->kind == b->kind;
  return plain_scalar(a) && plain_scalar(b) && !strcmp(vty(a), vty(b));
}

static char *gen_call(Node *node) {
  if (node->lhs->kind == ND_VAR && !strcmp(node->lhs->var->name, "alloca")) {
    char *n = conv(gen_expr(node->args), node->args->ty, ty_long);
    char *r = tmp();
    emit("%s = alloca u8, i64 %s", r, n);
    return r;
  }
  // sqrt(x), sqrtf(x): the instruction, and the library's only for a NaN
  // result, to set errno (gcc and clang do the same)
  if (node->lhs->kind == ND_VAR && !node->lhs->var->is_definition &&
      node->args && !node->args->next &&
      (!strcmp(node->lhs->var->name, "sqrt") || !strcmp(node->lhs->var->name, "sqrtf"))) {
    Type *ty = node->lhs->var->name[4] ? ty_float : ty_double;
    Node *a = node->args;
    if (a->ty->kind == ty->kind && node->ty->kind == ty->kind) {
      char *x = gen_expr(a), *s = slot(vty(ty)), *r = tmp(), *ok = tmp(), *v = tmp();
      char *slow = new_label(), *done = new_label();
      emit("%s = sqrt %s %s", r, vty(ty), x);
      store_as(s, vty(ty), r);
      emit("%s = ceq %s %s, %s", ok, vty(ty), r, r);
      br(ok, done, slow);
      label(slow);
      emit("%s = call %s @%s(%s %s)", v, vty(ty), gsym(node->lhs->var->name), vty(ty), x);
      store_as(s, vty(ty), v);
      jmp(done);
      label(done);
      return load_as(s, vty(ty));
    }
  }

  // strcpy(d, "literal"): a copy of the literal's known length, in
  // words (gcc and clang treat strcpy as a builtin)
  if (node->lhs->kind == ND_VAR && !node->lhs->var->is_definition &&
      !strcmp(node->lhs->var->name, "strcpy") && node->args && node->args->next &&
      !node->args->next->next) {
    Node *src = node->args->next;
    while (src->kind == ND_CAST)
      src = src->lhs;
    Obj *lit = src->kind == ND_VAR ? src->var : NULL;
    if (lit && lit->init_data && !lit->is_local && lit->ty->kind == TY_ARRAY &&
        lit->ty->base->size == 1 && !strncmp(lit->name, ".L..", 4)) {
      int n = strnlen(lit->init_data, lit->ty->array_len);
      if (n < lit->ty->array_len && n < 64) {
        char *d = gen_expr(node->args);
        char *sp = gen_expr(src);
        copy_mem(d, sp, n + 1, 8);
        return d;
      }
    }
  }

  Type *fty = node->func_ty;
  int nparams = 0;
  for (Type *p = fty->params; p; p = p->next)
    nparams++;

  // the arguments, left to right
  int nargs = 0;
  for (Node *a = node->args; a; a = a->next)
    nargs++;

  // a call through "int f();" to a function this file defines with a
  // fixed parameter list: called as defined (not variadic), so sigil can
  // inline it. The arguments arrived promoted; each converts to its
  // parameter's type, as the definition's own K&R promotion would.
  Type *def = NULL;
  if (fty->is_variadic && !fty->params && node->lhs->kind == ND_VAR &&
      node->lhs->var->is_function && node->lhs->var->is_definition) {
    Type *t = node->lhs->var->ty;
    int n = 0;
    bool ok = t->kind == TY_FUNC && !t->is_variadic;
    for (Type *p = ok ? t->params : NULL; p; p = p->next, n++)
      if (!plain_scalar(p))
        ok = false;
    for (Node *a = node->args; a && ok; a = a->next)
      if (!plain_scalar(a->ty) && a->ty->kind != TY_ARRAY)
        ok = false;
    if (ok && n == nargs && same_ret(t->return_ty, node->ty)) {
      def = t;
      fty = t;
      nparams = n;
    }
  }
  char **vals = calloc(nargs + 1, sizeof(char *));
  char **tys = calloc(nargs + 1, sizeof(char *));
  int i = 0;
  Type *pt = def ? def->params : NULL;
  for (Node *a = node->args; a; a = a->next, i++) {
    vals[i] = gen_expr(a);
    if (pt) {
      if (a->ty->kind == TY_ARRAY ? pt->kind != TY_PTR : 0)
        error_tok(a->tok, "an array passed for a non-pointer parameter");
      if (a->ty->kind != TY_ARRAY)
        vals[i] = conv(vals[i], a->ty, pt);
      tys[i] = vty(pt);
      pt = pt->next;
      continue;
    }
    if (i >= nparams && a->ty->kind == TY_LDOUBLE && !target_ldbl128)
      unsupported(a->tok, "a long double variadic argument");
    if (coerced(a->ty)) {
      tys[i] = "i64";
      vals[i] = pack(a->ty, vals[i]);
    } else if (is_agg(a->ty)) {
      tys[i] = agg_type(a->ty);
      vals[i] = bitcast(vals[i], "ptr(u8)", format("ptr(%s)", tys[i]));
    } else {
      tys[i] = vty(a->ty);
    }
  }

  // the callee: a named function or a pointer
  char *callee;
  if (node->lhs->kind == ND_VAR && node->lhs->var->ty->kind == TY_FUNC) {
    callee = format("@%s", gsym(node->lhs->var->name));
  } else {
    char *fp = gen_expr(node->lhs);
    callee = format("ptr(func) %s", bitcast(fp, "ptr(u8)", "ptr(func)"));
  }

  char *buf;
  size_t len;
  FILE *f = open_memstream(&buf, &len);
  // `...` before the variadic arguments: the callee's ABI may pass them
  // differently (amd64 counts vector registers in al, rv64 passes floats
  // in integer registers)
  bool dots = fty->is_variadic;
  for (int k = 0; k <= nargs; k++) {
    if (dots && k == nparams) {
      fprintf(f, "%s...", k ? ", " : "");
      dots = false;
    }
    if (k < nargs)
      fprintf(f, "%s%s %s", (k || (fty->is_variadic && nparams == 0)) ? ", " : "", tys[k], vals[k]);
  }
  fclose(f);

  Type *rt = node->ty;
  if (rt->kind == TY_VOID) {
    emit("call void %s(%s)", callee, buf);
    if (node->lhs->kind == ND_VAR && noreturn_fn(node->lhs->var)) {
      // nothing after it runs: the block ends here, so its path does
      // not merge back (and keep, say, a frame the others don't need)
      emit("hlt");
      term = true;
      label(new_label());
    }
    return NULL;
  }
  char *r = tmp();
  emit("%s = call %s %s(%s)", r, aty(rt), callee, buf);
  if (coerced(rt)) {
    // the value's storage: a slot of its own (sroa.c splits it)
    char *sl = slot("i64");
    unpack(rt, sl, r);
    return sl;
  }
  if (is_agg(rt))
    return bitcast(r, format("ptr(%s)", agg_type(rt)), "ptr(u8)");
  return r;
}

// ── variadic arguments ──────────────────────────────────────────────────

// The address of a va_list. The target's va_list is an array (amd64),
// a struct (arm64) or a void * (rv64); an array va_list that is a
// parameter has decayed into a pointer to its element.
static char *va_addr(Node *ap) {
  Type *ty = ap->ty;
  if (ty->kind == TY_ARRAY || (ty->kind == TY_PTR && is_agg(ty->base)))
    return gen_expr(ap);
  return gen_addr(ap);
}

static int va_size(Type *ty) {
  if (ty->kind == TY_PTR && is_agg(ty->base))
    return ty->base->size;
  return ty->size;
}

static char *gen_va_arg(Node *node) {
  Type *ty = node->ty;
  char *ap = va_addr(node->lhs);
  if (is_agg(ty) || ty->kind == TY_LDOUBLE || ty->kind == TY_ARRAY)
    unsupported(node->tok, "va_arg of an aggregate or long double");
  // the integers narrower than int arrived promoted to int
  Type *at = is_integer(ty) && int_size(ty) < 4 ? ty_int : ty;
  char *v = tmp();
  emit("%s = vaarg %s, ptr(u8) %s", v, vty(at), ap);
  return conv(v, at, ty);
}

// popcount, ctz and clz of a u32 or u64: sigIL's own instructions (native
// on arm64, expanded by sigil elsewhere)
static char *gen_bitcount(Node *node) {
  Type *at = node->lhs->ty;
  char *x = int_resize(gen_expr(node->lhs), at, ty_ulong);
  char *r;
  switch (node->val) {
  case BC_POPCOUNT:
    r = tmp();
    emit("%s = popcnt u64 %s", r, x);
    break;
  case BC_CTZ:
    // sigIL's own (one instruction on arm64); 64 for 0, which C leaves
    // undefined
    r = tmp();
    emit("%s = ctz u64 %s", r, x);
    break;
  default:
    if (at->size == 8) {
      r = tmp();
      emit("%s = clz u64 %s", r, x);
    } else {
      char *w = int_resize(x, ty_ulong, ty_uint);
      char *c = tmp();
      emit("%s = clz u32 %s", c, w);
      r = int_resize(c, ty_uint, ty_ulong);
    }
    break;
  }
  return int_resize(r, ty_ulong, ty_int);
}

// ── expressions ─────────────────────────────────────────────────────────

static char *cmp_op(NodeKind k, Type *ty) {
  bool u = ty->is_unsigned || is_ptrish(ty);
  switch (k) {
  case ND_EQ: return "ceq";
  case ND_NE: return "cne";
  case ND_LT: return u ? "cult" : "cslt";
  case ND_LE: return u ? "cule" : "csle";
  default: unreachable();
  }
}

// a float product that is an operand of `sum`, the two in one expression:
// C lets a target with the instruction round once (a*b + c as fmadd)
static void mark_contract(Node *sum, Node *n) {
  while (n->kind == ND_CAST && n->ty->kind == n->lhs->ty->kind)
    n = n->lhs;
  if (n->kind == ND_MUL && n->ty->kind == sum->ty->kind && !n->tok->no_contract)
    n->contract = true;
}

// signed int arithmetic does not overflow: an index can be 64-bit sums
static char *nsw(Node *node) {
  bool i = node->lhs->ty->kind == TY_INT && !node->lhs->ty->is_unsigned;
  return i && !opt_fwrapv ? "nsw " : "";
}

static char *gen_binary(Node *node) {
  bool i1 = want_i1;
  want_i1 = false;
  if ((node->kind == ND_ADD || node->kind == ND_SUB) && !node->tok->no_contract &&
      (node->ty->kind == TY_FLOAT || node->ty->kind == TY_DOUBLE)) {
    mark_contract(node, node->lhs);
    mark_contract(node, node->rhs);
  }
  Type *lt = node->lhs->ty;
  Type *rt = node->rhs->ty;
  char *l = gen_expr(node->lhs);
  // p + constant: the constant itself as the offset, which sroa needs to
  // split an array indexed by constants (x[4] ^= ...) into registers
  int64_t rc;
  if ((node->kind == ND_ADD || node->kind == ND_SUB) && is_ptrish(lt) &&
      !is_ptrish(rt) && try_eval_int(node->rhs, &rc)) {
    char *t = tmp();
    emit("%s = offset ptr(u8) %s, i64 %ld", t, l,
         (long)(node->kind == ND_SUB ? -(uint64_t)rc : (uint64_t)rc));
    return t;
  }
  char *r = gen_expr(node->rhs);

  if (is_cplx(lt))
    return c_binary(node->kind, lt, l, r, i1, node->ty);

  if (is_ld(lt)) {
    char *c;
    char *t = tmp();
    switch (node->kind) {
    case ND_ADD: return ld_arith("__addtf3", l, r);
    case ND_SUB: return ld_arith("__subtf3", l, r);
    case ND_MUL: return ld_arith("__multf3", l, r);
    case ND_DIV: return ld_arith("__divtf3", l, r);
    case ND_EQ: c = ld_cmp("__eqtf2", l, r); emit("%s = ceq i32 %s, 0", t, c); break;
    case ND_NE: c = ld_cmp("__netf2", l, r); emit("%s = cne i32 %s, 0", t, c); break;
    case ND_LT: c = ld_cmp("__lttf2", l, r); emit("%s = cslt i32 %s, 0", t, c); break;
    case ND_LE: c = ld_cmp("__letf2", l, r); emit("%s = csle i32 %s, 0", t, c); break;
    default: error_tok(node->tok, "invalid long double operation");
    }
    return i1 ? t : from_i1(t, node->ty);
  }

  // pointer arithmetic (chibicc scaled the integer already)
  if (node->kind == ND_ADD && is_ptrish(lt)) {
    char *n = conv(r, rt, ty_long);
    char *t = tmp();
    emit("%s = offset ptr(u8) %s, i64 %s", t, l, n);
    return t;
  }
  if (node->kind == ND_SUB && is_ptrish(lt) && !is_ptrish(rt)) {
    char *n = conv(r, rt, ty_long);
    char *neg = tmp();
    emit("%s = sub i64 0, %s", neg, n);
    char *t = tmp();
    emit("%s = offset ptr(u8) %s, i64 %s", t, l, neg);
    return t;
  }
  if (is_ptrish(lt) || is_ptrish(rt)) {
    // pointer difference and comparisons: as addresses
    char *li = is_ptrish(lt) ? bitcast(l, "ptr(u8)", "u64") : conv(l, lt, ty_ulong);
    char *ri = is_ptrish(rt) ? bitcast(r, "ptr(u8)", "u64") : conv(r, rt, ty_ulong);
    char *t = tmp();
    if (node->kind == ND_SUB) {
      emit("%s = sub u64 %s, %s", t, li, ri);
      return bitcast(t, "u64", vty(node->ty));
    }
    emit("%s = %s u64 %s, %s", t, cmp_op(node->kind, ty_ulong), li, ri);
    return i1 ? t : from_i1(t, node->ty);
  }


  char *ty = vty(lt);
  char *t = tmp();
  switch (node->kind) {
  case ND_ADD: emit("%s = add %s%s %s, %s", t, nsw(node), ty, l, r); return t;
  case ND_SUB: emit("%s = sub %s%s %s, %s", t, nsw(node), ty, l, r); return t;
  case ND_MUL:
    emit("%s = mul %s%s %s, %s", t, node->contract ? "contract " : nsw(node), ty, l, r);
    return t;
  case ND_DIV:
    emit("%s = %s %s %s, %s", t, node->ty->is_unsigned ? "udiv" : "div", ty, l, r);
    return t;
  case ND_MOD:
    emit("%s = %s %s %s, %s", t, node->ty->is_unsigned ? "urem" : "rem", ty, l, r);
    return t;
  case ND_BITAND: emit("%s = and %s %s, %s", t, ty, l, r); return t;
  case ND_BITOR: emit("%s = or %s %s, %s", t, ty, l, r); return t;
  case ND_BITXOR: emit("%s = xor %s %s, %s", t, ty, l, r); return t;
  case ND_SHL:
    emit("%s = shl %s %s, %s", t, ty, l, int_resize(r, rt, lt));
    return t;
  case ND_SHR:
    emit("%s = %s %s %s, %s", t, lt->is_unsigned ? "shr" : "sar", ty, l, int_resize(r, rt, lt));
    return t;
  case ND_EQ:
  case ND_NE:
  case ND_LT:
  case ND_LE:
    emit("%s = %s %s %s, %s", t, cmp_op(node->kind, lt), ty, l, r);
    return i1 ? t : from_i1(t, node->ty);
  default:
    error_tok(node->tok, "invalid expression");
  }
}

static char *gen_expr(Node *node) {
  switch (node->kind) {
  case ND_NULL_EXPR:
    return NULL;
  case ND_NUM: {
    if (is_cplx(node->ty)) {
      // an imaginary constant
      Type *e = node->ty->celem;
      if (is_ld(e))
        return c_make(node->ty, ld_const(0), ld_const(node->fval));
      return c_make(node->ty, float_const(e, 0), float_const(e, node->fval));
    }
    if (is_ld(node->ty))
      return ld_const(node->fval);
    if (is_flonum(node->ty))
      return float_const(node->ty, node->fval);
    char *t = tmp();
    if (node->ty->is_unsigned)
      emit("%s = copy %s %lu", t, vty(node->ty), (unsigned long)node->val);
    else
      emit("%s = copy %s %ld", t, vty(node->ty), (long)node->val);
    return t;
  }
  case ND_NEG: {
    char *v = gen_expr(node->lhs);
    if (is_ld(node->ty))
      return ld_arith("__negtf2", v, NULL);
    if (is_cplx(node->ty))
      return c_make(node->ty, c_neg(node->ty->celem, c_get(v, node->ty, 0)),
                    c_neg(node->ty->celem, c_get(v, node->ty, 1)));
    if (node->ty->kind == TY_DOUBLE || node->ty->kind == TY_FLOAT)
      return c_neg(node->ty, v);
    char *t = tmp();
    emit("%s = sub %s 0, %s", t, vty(node->ty), v);
    return t;
  }
  case ND_VAR:
    if (node->ty->kind == TY_FUNC) {
      // A C function designator has a sigIL ptr(func) address, while C
      // pointer values (including function pointers) use the backend's
      // generic ptr(u8) representation. Convert at the value boundary;
      // indirect calls cast it back to ptr(func) in gen_call.
      return bitcast(gen_addr(node), "ptr(func)", "ptr(u8)");
    }
    return load(node->ty, gen_addr(node));
  case ND_MEMBER: {
    char *a = gen_addr(node);
    bool u = in_union(node);
    any_access += u;
    bool q = node->member->is_bitfield && node->ty->is_volatile;
    vol_load += q;
    char *v = node->member->is_bitfield ? bitfield_load(node->member, a) : load(node->ty, a);
    vol_load -= q;
    any_access -= u;
    return v;
  }
  case ND_DEREF:
    return load(node->ty, gen_expr(node->lhs));
  case ND_REAL:
  case ND_IMAG:
    return c_get(gen_expr(node->lhs), node->lhs->ty, node->kind == ND_IMAG);
  case ND_CONJ: {
    char *v = gen_expr(node->lhs);
    return c_make(node->ty, c_get(v, node->ty, 0), c_neg(node->ty->celem, c_get(v, node->ty, 1)));
  }
  case ND_ADDR: {
    char *addr = gen_addr(node->lhs);
    if (node->lhs->ty->kind == TY_FUNC)
      return bitcast(addr, "ptr(func)", "ptr(u8)");
    return addr;
  }
  case ND_ASSIGN: {
    char *a = gen_addr(node->lhs);
    char *v = gen_expr(node->rhs);
    bool u = in_union(node->lhs);
    any_access += u;
    if (node->lhs->kind == ND_MEMBER && node->lhs->member->is_bitfield) {
      bool q = node->lhs->ty->is_volatile;
      vol_load += q;
      vol_store += q;
      bitfield_store(node->lhs->member, a, v, node->rhs->ty);
      vol_load -= q;
      vol_store -= q;
      any_access -= u;
      return v;
    }
    store(node->lhs->ty, a, v);
    any_access -= u;
    // a volatile object is not read back for the assignment's value
    return is_agg(node->ty) && !node->lhs->ty->is_volatile ? a : v;
  }
  case ND_STMT_EXPR: {
    char *v = NULL;
    for (Node *n = node->body; n; n = n->next) {
      if (!n->next && n->kind == ND_EXPR_STMT)
        v = gen_expr(n->lhs);
      else
        gen_stmt(n);
    }
    return v;
  }
  case ND_COMMA:
    gen_expr(node->lhs);
    return gen_expr(node->rhs);
  case ND_CAST:
    return conv(gen_expr(node->lhs), node->lhs->ty, node->ty);
  case ND_MEMZERO: {
    // a scalar is zeroed as a value of its own type: sigil promotes the
    // slot to SSA, which must not see an i64 0 stored into a pointer
    Type *ty = node->var->ty;
    vol_store += ty->is_volatile;
    if (by_addr(ty) || ty->kind == TY_LDOUBLE)
      zero_obj(var_addr(node->var), ty);
    else if (is_flonum(ty))
      store_as(var_addr(node->var), vty(ty), float_const(ty, 0));
    else if (is_ptrish(ty))
      store_as(var_addr(node->var), "ptr(u8)", bitcast("0", "i64", "ptr(u8)"));
    else
      store_as(var_addr(node->var), vty(ty), "0");
    vol_store -= ty->is_volatile;
    return NULL;
  }
  case ND_COND: {
    int64_t cv;
    if (try_eval_int(node->cond, &cv)) {
      Node *arm = cv ? node->then : node->els;
      char *v = gen_expr(arm);
      if (node->ty->kind == TY_VOID)
        return NULL;
      return is_agg(node->ty) ? v : conv(v, arm->ty, node->ty);
    }
    char *s = node->ty->kind == TY_VOID ? NULL : slot(is_agg(node->ty) ? "ptr(u8)" : vty(node->ty));
    char *lt = new_label(), *lf = new_label(), *le = new_label();
    gen_cond(node->cond, lt, lf);
    label(lt);
    char *a = gen_expr(node->then);
    if (s)
      store_as(s, is_agg(node->ty) ? "ptr(u8)" : vty(node->ty), conv(a, node->then->ty, node->ty));
    jmp(le);
    label(lf);
    char *b = gen_expr(node->els);
    if (s)
      store_as(s, is_agg(node->ty) ? "ptr(u8)" : vty(node->ty), conv(b, node->els->ty, node->ty));
    jmp(le);
    label(le);
    return s ? load_as(s, is_agg(node->ty) ? "ptr(u8)" : vty(node->ty)) : NULL;
  }
  case ND_NOT: {
    char *v = gen_expr(node->lhs);
    char *c = to_i1(v, node->lhs->ty);
    char *n = tmp();
    emit("%s = xor i1 %s, 1", n, c);
    return from_i1(n, node->ty);
  }
  case ND_BITNOT: {
    char *v = gen_expr(node->lhs);
    char *t = tmp();
    emit("%s = not %s %s", t, vty(node->ty), v);
    return t;
  }
  case ND_LOGAND:
  case ND_LOGOR: {
    int64_t cv;
    if (try_eval_int(node, &cv))
      return conv(cv ? "1" : "0", ty_int, node->ty);
    char *s = slot("i32");
    char *lt = new_label(), *lf = new_label(), *le = new_label();
    gen_cond(node, lt, lf);
    label(lt);
    store_as(s, "i32", "1");
    jmp(le);
    label(lf);
    store_as(s, "i32", "0");
    jmp(le);
    label(le);
    return conv(load_as(s, "i32"), ty_int, node->ty);
  }
  case ND_FUNCALL:
    return gen_call(node);
  case ND_LABEL_VAL: {
    // its number in the function (parse.c, label_value)
    char *t = tmp();
    emit("%s = copy i64 %ld", t, node->val);
    return conv(t, ty_long, node->ty);
  }
  case ND_CAS:
  case ND_EXCH:
    unsupported(node->tok, "an atomic operation");
  case ND_VA_START:
    emit("vastart ptr(u8) %s", va_addr(node->lhs));
    return NULL;
  case ND_VA_END:
    gen_expr(node->lhs);
    return NULL;
  case ND_VA_COPY: {
    int size = va_size(node->lhs->ty);
    char *dst = va_addr(node->lhs);
    copy_mem(dst, va_addr(node->rhs), size, 8);
    return NULL;
  }
  case ND_VA_ARG:
    return gen_va_arg(node);
  case ND_BITCOUNT:
    return gen_bitcount(node);
  default:
    return gen_binary(node);
  }
}

// ── statements ──────────────────────────────────────────────────────────

static void gen_return_value(Node *e) {
  Type *rt = current_fn->ty->return_ty;
  char *v = gen_expr(e);
  if (rt->kind == TY_VOID) {
    emit("ret void");
  } else if (coerced(rt)) {
    emit("ret i64 %s", pack(rt, v));
  } else if (is_agg(rt)) {
    char *an = agg_type(rt);
    emit("ret %s %s", an, bitcast(v, "ptr(u8)", format("ptr(%s)", an)));
  } else {
    emit("ret %s %s", vty(rt), conv(v, e->ty, rt));
  }
  term = true;
}

// can a condition be generated twice? Not when it holds a labelled
// statement (a GNU statement expression, an inlined body with a return
// label): its labels would be defined twice. Expressions alone make
// fresh labels each time.
static bool copyable_cond(Node *n) {
  if (!n)
    return true;
  if (n->kind == ND_STMT_EXPR) {
    for (Node *s = n->body; s; s = s->next)
      if (s->kind != ND_EXPR_STMT || !copyable_cond(s->lhs))
        return false;
    return true;
  }
  Node *kids[] = {n->lhs, n->rhs, n->cond, n->then, n->els, n->cas_addr,
                  n->cas_old, n->cas_new};
  for (int i = 0; i < 8; i++)
    if (!copyable_cond(kids[i]))
      return false;
  for (Node *a = n->args; a; a = a->next)
    if (!copyable_cond(a))
      return false;
  return true;
}

// a dense switch: one sigIL jump table (`switch`) indexed by cond - min,
// in place of a compare per case. Gaps and values past the table go to the
// default. 0 when the cases are few or sparse, or a range is wide: the
// caller compares case by case.
static bool gen_switch_table(Node *node, char *v, Type *ct) {
  enum { MinCases = 4, MaxTable = 4096 };
  long lo = 0, hi = 0;
  int ncase = 0;
  for (Node *n = node->case_next; n; n = n->case_next) {
    if (n->end - n->begin >= MaxTable)
      return false;
    if (!ncase || n->begin < lo)
      lo = n->begin;
    if (!ncase || n->end > hi)
      hi = n->end;
    ncase += (int)(n->end - n->begin) + 1;
  }
  if (ncase < MinCases)
    return false;
  // the span, without overflow: at most 4 slots per value
  unsigned long span = (unsigned long)hi - (unsigned long)lo + 1;
  if (span == 0 || span > MaxTable - 1 || span > 4ul * (unsigned long)ncase)
    return false;
  char *dflt = lbl(node->default_case ? node->default_case->label : node->brk_label);
  char **tgt = calloc(span, sizeof(char *));
  for (Node *n = node->case_next; n; n = n->case_next)
    for (unsigned long k = 0; k <= (unsigned long)(n->end - n->begin); k++) {
      unsigned long at = (unsigned long)n->begin - (unsigned long)lo + k;
      if (!tgt[at])
        tgt[at] = lbl(n->label);
    }
  char *w = int_resize(v, ct, ty_long);
  char *d = tmp();
  emit("%s = sub i64 %s, %ld", d, w, lo);
  char *line = format("switch %s, @%s", d, dflt);
  for (unsigned long k = 0; k < span; k++)
    line = format("%s, @%s", line, tgt[k] ? tgt[k] : dflt);
  emit("%s", line);
  term = true;
  free(tgt);
  return true;
}

static void gen_stmt(Node *node) {
  switch (node->kind) {
  case ND_IF: {
    int64_t cv;
    if (try_eval_int(node->cond, &cv)) {
      Node *live = cv ? node->then : node->els;
      Node *dead = cv ? node->els : node->then;
      if (!has_label(dead)) {
        if (live)
          gen_stmt(live);
        return;
      }
    }
    char *lt = new_label(), *lf = new_label(), *le = new_label();
    gen_cond(node->cond, lt, lf);
    label(lt);
    gen_stmt(node->then);
    jmp(le);
    label(lf);
    if (node->els)
      gen_stmt(node->els);
    jmp(le);
    label(le);
    return;
  }
  case ND_FOR: {
    char *top = new_label(), *body = new_label();
    char *brk = lbl(node->brk_label), *cont = lbl(node->cont_label);
    if (node->init)
      gen_stmt(node->init);
    if (node->cond && copyable_cond(node->cond)) {
      // rotated, as `if (c) do body while (c)`: the body then heads the
      // loop and runs whenever the loop is left, which lets sigil hoist
      // its invariant loads (licm.c); the test is made twice
      gen_cond(node->cond, body, brk);
      label(body);
      gen_stmt(node->then);
      jmp(cont);
      label(cont);
      if (node->inc)
        gen_expr(node->inc);
      gen_cond(node->cond, body, brk);
      label(brk);
      return;
    }
    jmp(top);
    label(top);
    if (node->cond)
      gen_cond(node->cond, body, brk);
    else
      jmp(body);
    label(body);
    gen_stmt(node->then);
    jmp(cont);
    label(cont);
    if (node->inc)
      gen_expr(node->inc);
    jmp(top);
    label(brk);
    return;
  }
  case ND_DO: {
    char *top = new_label();
    char *brk = lbl(node->brk_label), *cont = lbl(node->cont_label);
    jmp(top);
    label(top);
    gen_stmt(node->then);
    jmp(cont);
    label(cont);
    gen_cond(node->cond, top, brk);
    label(brk);
    return;
  }
  case ND_SWITCH: {
    Type *ct = node->cond->ty;
    char *ty = vty(ct);
    char *v = gen_expr(node->cond);
    if (gen_switch_table(node, v, ct)) {
      gen_stmt(node->then);
      label(lbl(node->brk_label));
      return;
    }
    for (Node *n = node->case_next; n; n = n->case_next) {
      char *next = new_label();
      char *c = tmp();
      if (n->begin == n->end) {
        emit("%s = ceq %s %s, %ld", c, ty, v, n->begin);
      } else {
        // [GNU] case ranges: v - begin <= end - begin, unsigned
        char *d = tmp();
        emit("%s = sub %s %s, %ld", d, ty, v, n->begin);
        emit("%s = cule %s %s, %ld", c, ty, d, n->end - n->begin);
      }
      br(c, lbl(n->label), next);
      label(next);
    }
    if (node->default_case)
      jmp(lbl(node->default_case->label));
    else
      jmp(lbl(node->brk_label));
    gen_stmt(node->then);
    label(lbl(node->brk_label));
    return;
  }
  case ND_CASE:
    label(lbl(node->label));
    gen_stmt(node->lhs);
    return;
  case ND_BLOCK:
    for (Node *n = node->body; n; n = n->next)
      gen_stmt(n);
    return;
  case ND_GOTO:
    jmp(lbl(node->unique_label));
    return;
  case ND_GOTO_EXPR: {
    // a switch over the function's numbered labels; a number of no label
    // is undefined behavior, sent to the first
    char *v = gen_expr(node->lhs);
    if (!current_fn->lv_count)
      error_tok(node->tok, "a computed goto in a function that takes no label's address");
    char *w = conv(v, node->lhs->ty, ty_long);
    char *d = tmp();
    emit("%s = sub i64 %s, 1", d, w);
    char *first = lbl(current_fn->lv_labels[0]);
    char *line = format("switch %s, @%s", d, first);
    for (int k = 0; k < current_fn->lv_count; k++)
      line = format("%s, @%s", line, lbl(current_fn->lv_labels[k]));
    emit("%s", line);
    term = true;
    return;
  }
  case ND_LABEL:
    label(lbl(node->unique_label));
    gen_stmt(node->lhs);
    return;
  case ND_RETURN:
    if (node->lhs) {
      gen_return_value(node->lhs);
    } else {
      emit("ret void");
      term = true;
    }
    return;
  case ND_EXPR_STMT:
    gen_expr(node->lhs);
    return;
  case ND_ASM:
    unsupported(node->tok, "inline assembly");
  default:
    error_tok(node->tok, "invalid statement");
  }
}

// ── data ────────────────────────────────────────────────────────────────

static void emit_data(Obj *prog) {
  for (Obj *var = prog; var; var = var->next) {
    if (var->is_function || !var->is_definition)
      continue;
    // C statics and string literals stay local to the object
    bool local = var->is_static || var->name[0] == '.';
    // -fcommon: a tentative definition ("int x;") merges at link time
    // with the same one in other objects
    bool common = opt_fcommon && var->is_tentative && !local &&
                  !var->is_weak && !var->section &&
                  !var->is_tls && !var->init_data;
    fprintf(out, "%s%s%sdata @%s = { ", var->is_tls ? "thread " : "",
            local ? "static " : "", common ? "common " : "",
            gsym(var->name));
    if (!var->init_data) {
      fprintf(out, "skip %d }\n", var->ty->size > 0 ? var->ty->size : 1);
      continue;
    }
    Relocation *rel = var->rel;
    int pos = 0;
    bool first = true;
    while (pos < var->ty->size) {
      if (!first)
        fprintf(out, ", ");
      first = false;
      if (rel && rel->offset == pos) {
        fprintf(out, "addr @%s", gsym(*rel->label));
        if (rel->addend != 0)
          fprintf(out, " + %ld", rel->addend);
        rel = rel->next;
        pos += 8;
      } else {
        fprintf(out, "b %d", (unsigned char)var->init_data[pos++]);
      }
    }
    if (first)
      fprintf(out, "skip 1");
    fprintf(out, " }\n");
  }
}

// ── functions ───────────────────────────────────────────────────────────

// sigIL's lines about a symbol, before its definition and uses: `weak @x`,
// `section @x "s"`, `align @x N` (book 29.5)
static void emit_symbol_attrs(Obj *prog) {
  HashMap seen = {0};
  for (Obj *v = prog; v; v = v->next) {
    if (v->is_function && v->is_definition && !v->is_live)
      continue;
    // an attribute sigIL has no form for: alias, ifunc, weakref
    if (v->unsup)
      error_tok(v->unsup, "this attribute is not supported");
    if (hashmap_get(&seen, v->name))
      continue;
    char *s = gsym(v->name);
    bool align = v->is_definition && v->align > (v->is_function ? 16 : 8);
    if (v->is_weak && !v->is_static)
      fprintf(out, "weak @%s\n", s);
    if (v->section && v->is_definition)
      fprintf(out, "section @%s \"%s\"\n", s, v->section);
    if (align)
      fprintf(out, "align @%s %d\n", s, v->align);
    if (v->is_weak || (v->section && v->is_definition) || align)
      hashmap_put(&seen, v->name, v);
  }
}

// [GNU] constructor and destructor: a pointer in .init_array / .fini_array,
// which the C startup calls in the order of the priorities
static void emit_ctor(Obj *fn, int prio, char *sec) {
  if (!prio)
    return;
  char *name = format("%sctor.%s%s", opt_sigil_prefix, gsym(fn->name), sec);
  // priority 65535, the default, is the plain section, which comes last
  fprintf(out, prio == 65536 ? "section @%s \"%s\"\n" : "section @%s \"%s.%05d\"\n",
          name, sec, prio - 1);
  fprintf(out, "static data @%s = { addr @%s }\n", name, gsym(fn->name));
}

static void alloc_local(Obj *var) {
  var->offset = ++nvar;
  if (var->unsup)
    error_tok(var->unsup, "this attribute is not supported");
  if (var->ty->kind == TY_VLA) {
    fprintf(ab, "    %%m%d = alloca ptr(u8)\n", var->offset);
    fprintf(ab, "    %%v%d = bitcast ptr(ptr(u8)) %%m%d to ptr(u8)\n", var->offset, var->offset);
    return;
  }
  int al = var->align >= 8 ? 8 : var->align >= 4 ? 4 : var->align >= 2 ? 2 : 1;
  char *unit = al == 8 ? "i64" : al == 4 ? "i32" : al == 2 ? "i16" : "u8";
  int n = (var->ty->size + al - 1) / al;
  if (n <= 0)
    n = 1;
  if (var->align > 16) {
    // asked for more than a slot has: the aligned address inside one
    // that is larger
    int v = var->offset, a = var->align;
    fprintf(ab, "    %%m%d = alloca i64, i64 %d\n", v, n + a / 8 - 1);
    fprintf(ab, "    %%o%d = bitcast ptr(i64) %%m%d to ptr(u8)\n", v, v);
    fprintf(ab, "    %%q%d = bitcast ptr(u8) %%o%d to u64\n", v, v);
    fprintf(ab, "    %%g%d = sub u64 0, %%q%d\n", v, v);
    fprintf(ab, "    %%h%d = and u64 %%g%d, %d\n", v, v, a - 1);
    fprintf(ab, "    %%i%d = bitcast u64 %%h%d to i64\n", v, v);
    fprintf(ab, "    %%v%d = offset ptr(u8) %%o%d, i64 %%i%d\n", v, v, v);
    return;
  }
  if (var->align == 16) {
    // a pointer to it may go to code that loads it whole (movaps)
    unit = "f128";
    n = (var->ty->size + 15) / 16;
  }
  fprintf(ab, "    %%m%d = alloca %s, i64 %d\n", var->offset, unit, n);
  fprintf(ab, "    %%v%d = bitcast ptr(%s) %%m%d to ptr(u8)\n", var->offset, unit, var->offset);
}

static void emit_function(Obj *fn) {
  current_fn = fn;
  ntmp = 0;
  nlbl = 0;
  term = false;
  fb = open_memstream(&fb_buf, &fb_len);
  ab = open_memstream(&ab_buf, &ab_len);

  Type *rt = fn->ty->return_ty;
  Obj *params = fn->params;
  // chibicc's hidden buffer for a large struct result: sigil returns
  // aggregates itself
  if (is_agg(rt) && rt->size > 16 && params && !*params->name)
    params = params->next;

  for (Obj *var = fn->locals; var; var = var->next)
    alloc_local(var);

  char *hbuf;
  size_t hlen;
  FILE *h = open_memstream(&hbuf, &hlen);
  fprintf(h, "%s%sfunc %s @%s(", fn->is_noinline ? "noinline " : "", fn->is_static ? "" : "pub ", rt->kind == TY_VOID ? "void" : aty(rt), gsym(fn->name));
  int k = 0;
  for (Obj *p = params; p; p = p->next, k++) {
    fprintf(h, "%s%s %%p%d", k ? ", " : "", aty(p->ty), k);
    // the incoming value into the parameter's slot
    if (coerced(p->ty)) {
      unpack(p->ty, format("%%v%d", p->offset), format("%%p%d", k));
    } else if (is_agg(p->ty)) {
      char *an = agg_type(p->ty);
      char *src = bitcast(format("%%p%d", k), format("ptr(%s)", an), "ptr(u8)");
      copy_obj(format("%%v%d", p->offset), src, p->ty);
    } else {
      store(p->ty, format("%%v%d", p->offset), format("%%p%d", k));
    }
  }
  if (fn->ty->is_variadic)
    fprintf(h, "%s...", k ? ", " : "");
  fprintf(h, ") {\n@entry:\n");
  fclose(h);

  gen_stmt(fn->body);
  if (!term) {
    if (rt->kind == TY_VOID)
      emit("ret void");
    else if (is_agg(rt))
      emit("halt");
    else if (is_flonum(rt))
      emit("ret %s %s", vty(rt), float_const(rt, 0));
    else
      emit("ret %s 0", vty(rt));
    term = true;
  }
  fclose(fb);
  fclose(ab);
  fprintf(out, "%s%s%s}\n\n", hbuf, ab_buf, fb_buf);
  free(hbuf);
  free(fb_buf);
  free(ab_buf);
}

void sigil_codegen(Obj *prog, FILE *o) {
  FILE *body;
  char *body_buf;
  size_t body_len;
  inline_calls(prog);
  if (!opt_olevel || strcmp(opt_olevel, "-O0"))
    unroll_loops(prog);
  out = body = open_memstream(&body_buf, &body_len);
  tb = open_memstream(&tb_buf, &tb_len);

  for (Obj *v = prog; v; v = v->next)
    if (v->is_static)
      hashmap_put(&statics, v->name, (void *)1);

  // every thread-local is declared up front, so sigil addresses it with
  // TLS sequences whether it is defined here or in another module
  for (Obj *v = prog; v; v = v->next)
    if (!v->is_function && v->is_tls)
      fprintf(out, "thread @%s\n", gsym(v->name));
  emit_symbol_attrs(prog);
  for (Obj *fn = prog; fn; fn = fn->next)
    if (fn->is_function && fn->is_definition && fn->is_live) {
      emit_ctor(fn, fn->ctor, ".init_array");
      emit_ctor(fn, fn->dtor, ".fini_array");
    }
  emit_data(prog);
  for (Obj *fn = prog; fn; fn = fn->next) {
    if (!fn->is_function || !fn->is_definition || !fn->is_live)
      continue;
    emit_function(fn);
  }
  fclose(body);
  fclose(tb);
  fprintf(o, "// generated by sigcc (Sigma book 26.4.2)\n");
  fwrite(tb_buf, tb_len, 1, o);
  fwrite(body_buf, body_len, 1, o);
}
