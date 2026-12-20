// Full unrolling of short counted loops whose index picks elements of a
// local array, after clang's full unroll (LLVM LoopUnrollPass: a loop
// with a constant trip count and a small body is replaced by its copies).
//
//   for (i = 0; i < 16; ++i)  x[i] = in[i];
//
// becomes sixteen statements with i a constant in each, then i = 16. What
// it buys is in sigil: an array indexed only by constants splits into one
// slot per element (sroa.c) and each goes in a register, as clang's SROA
// does once its unroller has run. A loop qualifies when:
//   - init, condition and step touch nothing but the index, a local
//     non-volatile integer whose address is never taken, and the body never assigns it;
//   - running them from the init gives 1 .. MaxTrips trips;
//   - the body has no labels, gotos (break, continue), switches, inner
//     loops or VLAs, and is small (MaxNodes, MaxGrowth over all copies);
//   - the body indexes a local array with the index, the case unrolling
//     pays for (other loops keep their branches and their size).

#include "sigcc.h"

enum { MaxTrips = 16, MaxNodes = 48, MaxGrowth = 640 };

// ── evaluating init, condition and step with the index known ──────────

typedef struct {
  Obj *iv;
  int64_t val;
  bool set;
} Env;

static int64_t trunc_to(Type *ty, int64_t v) {
  switch (ty->size) {
  case 1: return ty->is_unsigned ? (int64_t)(uint8_t)v : (int64_t)(int8_t)v;
  case 2: return ty->is_unsigned ? (int64_t)(uint16_t)v : (int64_t)(int16_t)v;
  case 4: return ty->is_unsigned ? (int64_t)(uint32_t)v : (int64_t)(int32_t)v;
  default: return v;
  }
}

// the value of n, or false if it is anything but arithmetic on the index
static bool ev(Node *n, Env *e, int64_t *out) {
  int64_t a, b;
  switch (n->kind) {
  case ND_NUM:
    if (!is_integer(n->ty))
      return false;
    *out = n->val;
    return true;
  case ND_VAR:
    if (n->var != e->iv || !e->set)
      return false;
    *out = e->val;
    return true;
  case ND_CAST:
    if (!is_integer(n->ty) || !ev(n->lhs, e, &a))
      return false;
    *out = trunc_to(n->ty, a);
    return true;
  case ND_ADD: case ND_SUB: case ND_MUL:
    if (!is_integer(n->ty) || !ev(n->lhs, e, &a) || !ev(n->rhs, e, &b))
      return false;
    *out = trunc_to(n->ty, n->kind == ND_ADD ? (int64_t)((uint64_t)a + (uint64_t)b)
                         : n->kind == ND_SUB ? (int64_t)((uint64_t)a - (uint64_t)b)
                                             : (int64_t)((uint64_t)a * (uint64_t)b));
    return true;
  case ND_EQ: case ND_NE: case ND_LT: case ND_LE: {
    if (!is_integer(n->lhs->ty) || !ev(n->lhs, e, &a) || !ev(n->rhs, e, &b))
      return false;
    bool u = n->lhs->ty->is_unsigned;
    bool lt = u ? (uint64_t)a < (uint64_t)b : a < b;
    *out = n->kind == ND_EQ ? a == b : n->kind == ND_NE ? a != b
         : n->kind == ND_LT ? lt : (lt || a == b);
    return true;
  }
  case ND_ASSIGN:
    if (n->lhs->kind != ND_VAR || n->lhs->var != e->iv || !ev(n->rhs, e, &a))
      return false;
    e->val = trunc_to(e->iv->ty, a);
    e->set = true;
    *out = e->val;
    return true;
  case ND_COMMA:
    return ev(n->lhs, e, &a) && ev(n->rhs, e, out);
  case ND_EXPR_STMT:
    return ev(n->lhs, e, out);
  case ND_MEMZERO:
    if (n->var != e->iv)
      return false;
    e->val = 0;
    e->set = true;
    *out = 0;
    return true;
  case ND_BLOCK:
    *out = 0;
    for (Node *s = n->body; s; s = s->next)
      if (!ev(s, e, out))
        return false;
    return true;
  default:
    return false;
  }
}

// the variable the init assigns last: the index
static Obj *index_of(Node *init) {
  Obj *v = NULL;
  for (Node *s = init; s; s = s->next) {
    if (s->kind == ND_BLOCK) {
      Obj *w = index_of(s->body);
      if (w)
        v = w;
      continue;
    }
    Node *x = s->kind == ND_EXPR_STMT ? s->lhs : s;
    while (x && x->kind == ND_COMMA)
      x = x->rhs;
    if (x && x->kind == ND_ASSIGN && x->lhs->kind == ND_VAR)
      v = x->lhs->var;
  }
  if (!v || !v->is_local || !is_integer(v->ty) || v->ty->is_volatile)
    return NULL;
  return v;
}

// ── the body ───────────────────────────────────────────────────────────

typedef struct {
  Obj *iv;
  int nodes;
  bool bad;
  bool indexes;  // a local array indexed with the index
} Scan;

static bool mentions(Node *n, Obj *v) {
  if (!n)
    return false;
  if (n->kind == ND_VAR && n->var == v)
    return true;
  if (mentions(n->lhs, v) || mentions(n->rhs, v) || mentions(n->cond, v) ||
      mentions(n->then, v) || mentions(n->els, v) || mentions(n->init, v) ||
      mentions(n->inc, v))
    return true;
  for (Node *b = n->body; b; b = b->next)
    if (mentions(b, v))
      return true;
  for (Node *a = n->args; a; a = a->next)
    if (mentions(a, v))
      return true;
  return false;
}

// a local array, reached through casts
static bool local_array(Node *n) {
  while (n && n->kind == ND_CAST)
    n = n->lhs;
  return n && n->kind == ND_VAR && n->var->is_local && n->var->ty->kind == TY_ARRAY;
}

static void scan(Node *n, Scan *s);

static void scan_list(Node *n, Scan *s) {
  for (; n; n = n->next)
    scan(n, s);
}

static void scan(Node *n, Scan *s) {
  if (!n || s->bad)
    return;
  s->nodes++;
  switch (n->kind) {
  case ND_GOTO: case ND_GOTO_EXPR: case ND_LABEL: case ND_LABEL_VAL:
  case ND_SWITCH: case ND_CASE: case ND_FOR: case ND_DO: case ND_ASM:
  case ND_VLA_PTR: case ND_RETURN:
    s->bad = true;
    return;
  case ND_ASSIGN:
    if (n->lhs->kind == ND_VAR && n->lhs->var == s->iv)
      s->bad = true;
    break;
  case ND_ADDR:
    if (mentions(n->lhs, s->iv) && n->lhs->kind == ND_VAR)
      s->bad = true;
    break;
  case ND_ADD:
    // &x[i]: a local array plus a scaled index
    if ((local_array(n->lhs) && mentions(n->rhs, s->iv)) ||
        (local_array(n->rhs) && mentions(n->lhs, s->iv)))
      s->indexes = true;
    break;
  case ND_FUNCALL:
    if (n->lhs->kind == ND_VAR && !strcmp(n->lhs->var->name, "alloca"))
      s->bad = true;
    break;
  default:
    break;
  }
  scan(n->lhs, s);
  scan(n->rhs, s);
  scan(n->cond, s);
  scan(n->then, s);
  scan(n->els, s);
  scan(n->init, s);
  scan(n->inc, s);
  scan_list(n->body, s);
  scan_list(n->args, s);
}

// is the index's address taken anywhere in the function?
static bool addressed(Node *n, Obj *v) {
  if (!n)
    return false;
  if (n->kind == ND_ADDR && n->lhs && n->lhs->kind == ND_VAR && n->lhs->var == v)
    return true;
  if (addressed(n->lhs, v) || addressed(n->rhs, v) || addressed(n->cond, v) ||
      addressed(n->then, v) || addressed(n->els, v) || addressed(n->init, v) ||
      addressed(n->inc, v))
    return true;
  for (Node *b = n->body; b; b = b->next)
    if (addressed(b, v))
      return true;
  for (Node *a = n->args; a; a = a->next)
    if (addressed(a, v))
      return true;
  return false;
}

// ── copying ────────────────────────────────────────────────────────────

static Node *copy(Node *n, Obj *iv, int64_t k);

static Node *copy_list(Node *n, Obj *iv, int64_t k) {
  Node head = {0};
  Node *cur = &head;
  for (; n; n = n->next)
    cur = cur->next = copy(n, iv, k);
  return head.next;
}

// n with the index replaced by the constant k
static Node *copy(Node *n, Obj *iv, int64_t k) {
  if (!n)
    return NULL;
  Node *d = calloc(1, sizeof(Node));
  if (n->kind == ND_VAR && n->var == iv) {
    d->kind = ND_NUM;
    d->tok = n->tok;
    d->ty = n->ty;
    d->val = k;
    return d;
  }
  *d = *n;
  d->next = NULL;
  d->lhs = copy(n->lhs, iv, k);
  d->rhs = copy(n->rhs, iv, k);
  d->cond = copy(n->cond, iv, k);
  d->then = copy(n->then, iv, k);
  d->els = copy(n->els, iv, k);
  d->init = copy(n->init, iv, k);
  d->inc = copy(n->inc, iv, k);
  d->body = copy_list(n->body, iv, k);
  d->args = copy_list(n->args, iv, k);
  return d;
}

// the statement for a loop that qualifies, or NULL
static Node *unrolled(Node *loop, Node *fnbody) {
  if (!loop->init || !loop->cond || !loop->inc || !loop->then)
    return NULL;
  Obj *iv = index_of(loop->init);
  if (!iv || addressed(fnbody, iv))
    return NULL;

  Scan s = {iv};
  scan(loop->then, &s);
  if (getenv("SIGCC_UNROLL_DEBUG"))
    fprintf(stderr, "unroll: line %d: bad %d indexes %d nodes %d\n",
            loop->tok->line_no, s.bad, s.indexes, s.nodes);
  if (s.bad || !s.indexes || s.nodes > MaxNodes)
    return NULL;

  Env e = {iv};
  int64_t t, vals[MaxTrips];
  if (!ev(loop->init, &e, &t) || !e.set)
    return NULL;
  int n = 0;
  for (;;) {
    if (!ev(loop->cond, &e, &t))
      return NULL;
    if (!t)
      break;
    if (n == MaxTrips)
      return NULL;
    vals[n++] = e.val;
    if (!ev(loop->inc, &e, &t))
      return NULL;
  }
  if (n == 0 || n * s.nodes > MaxGrowth)
    return NULL;

  // init (it may declare the index), the copies, then the index's final
  // value for code after the loop
  Node head = {0};
  Node *cur = &head;
  cur = cur->next = loop->init;
  while (cur->next)
    cur = cur->next;
  for (int k = 0; k < n; k++)
    cur = cur->next = copy(loop->then, iv, vals[k]);
  Node *v = calloc(1, sizeof(Node));
  v->kind = ND_VAR;
  v->tok = loop->tok;
  v->var = iv;
  v->ty = iv->ty;
  Node *num = calloc(1, sizeof(Node));
  num->kind = ND_NUM;
  num->tok = loop->tok;
  num->ty = iv->ty;
  num->val = e.val;
  Node *as = calloc(1, sizeof(Node));
  as->kind = ND_ASSIGN;
  as->tok = loop->tok;
  as->lhs = v;
  as->rhs = num;
  as->ty = iv->ty;
  Node *st = calloc(1, sizeof(Node));
  st->kind = ND_EXPR_STMT;
  st->tok = loop->tok;
  st->lhs = as;
  cur = cur->next = st;

  Node *b = calloc(1, sizeof(Node));
  b->kind = ND_BLOCK;
  b->tok = loop->tok;
  b->body = head.next;
  return b;
}

static void walk(Node **slot, Node *fnbody);

static void walk_list(Node **slot, Node *fnbody) {
  for (; *slot; slot = &(*slot)->next)
    walk(slot, fnbody);
}

static void walk(Node **slot, Node *fnbody) {
  Node *n = *slot;
  if (!n)
    return;
  if (n->kind == ND_FOR) {
    Node *u = unrolled(n, fnbody);
    if (u) {
      u->next = n->next;
      *slot = u;
      return;
    }
  }
  walk(&n->lhs, fnbody);
  walk(&n->rhs, fnbody);
  walk(&n->then, fnbody);
  walk(&n->els, fnbody);
  walk_list(&n->body, fnbody);
}

void unroll_loops(Obj *prog) {
  if (getenv("SIGCC_NOUNROLL"))
    return;
  for (Obj *fn = prog; fn; fn = fn->next)
    if (fn->is_function && fn->is_live && fn->body)
      walk(&fn->body, fn->body);
}
