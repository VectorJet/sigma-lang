// Inlining: a call to a small function defined in the same translation
// unit becomes a copy of its body. sigil's own inliner (sigil/inline.c)
// sees only functions defined earlier in the file, so this is where C's small helpers
// (static inline accessors, predicates, wrappers) stop costing a call
// and the spills of every live caller-saved register around it.
//
// The call `f(a, b)` becomes the statement expression
//
//   ({ p0 = a; p1 = b; <f's body, return v as r = v; goto end;> end: r; })
//
// where p0, p1, r and f's locals are fresh locals of the caller, and f's
// labels fresh labels. The out-of-line f is still emitted.

#include "sigcc.h"

// the largest body (in nodes) inlined, and for a function declared inline
#define INLINE_MAX 40
#define INLINE_MAX_HINT 240
// inlining into a body that has grown past this stops
#define CALLER_MAX 20000

typedef struct {
  Obj **from, **to;
  int n, cap;
} VarMap;

typedef struct {
  Node **from, **to;
  int n, cap;
} NodeMap;

typedef struct {
  char **from, **to;
  int n, cap;
} LabelMap;

static int ninline;
static Obj *params_of(Obj *fn);

static Node *mk(NodeKind kind, Token *tok) {
  Node *n = calloc(1, sizeof(Node));
  n->kind = kind;
  n->tok = tok;
  return n;
}

static Node *mk_var(Obj *var, Token *tok) {
  Node *n = mk(ND_VAR, tok);
  n->var = var;
  return n;
}

static Node *mk_unary(NodeKind kind, Node *lhs, Token *tok) {
  Node *n = mk(kind, tok);
  n->lhs = lhs;
  return n;
}

static Node *mk_assign(Node *lhs, Node *rhs, Token *tok) {
  Node *n = mk(ND_ASSIGN, tok);
  n->lhs = lhs;
  n->rhs = rhs;
  return n;
}

// ── eligibility ─────────────────────────────────────────────────────────

// the node count of a tree, or -1 when it holds something that does not
// survive being copied into another function
static int count(Node *n);

static int count_list(Node *n) {
  int c = 0;
  for (; n; n = n->next) {
    int k = count(n);
    if (k < 0)
      return -1;
    c += k;
  }
  return c;
}

static int count(Node *n) {
  if (!n)
    return 0;
  switch (n->kind) {
  case ND_ASM:
  case ND_LABEL_VAL:
  case ND_GOTO_EXPR:
  case ND_VLA_PTR:
  case ND_VA_START:
  case ND_VA_ARG:
  case ND_VA_COPY:
  case ND_VA_END:
    return -1;
  case ND_FUNCALL:
    // alloca belongs to its own frame
    if (n->lhs->kind == ND_VAR && !strcmp(n->lhs->var->name, "alloca"))
      return -1;
    break;
  default:
    break;
  }
  Node *kids[] = {n->lhs, n->rhs, n->cond, n->then, n->els, n->init, n->inc,
                  n->cas_addr, n->cas_old, n->cas_new, n->atomic_expr};
  int c = 1;
  for (int i = 0; i < (int)(sizeof kids / sizeof kids[0]); i++) {
    int k = count(kids[i]);
    if (k < 0)
      return -1;
    c += k;
  }
  int k = count_list(n->body);
  if (k < 0)
    return -1;
  c += k;
  k = count_list(n->args);
  if (k < 0)
    return -1;
  return c + k;
}

// a call inside a loop: a static callee there gets the inline limit, as
// gcc's -O2 inlines small static functions on hot paths
static int loop_depth;

// references to each function in the translation unit (calls, addresses
// in code, pointers in data), before any inlining: a static function
// referenced once is taken whole by its one caller, whatever its size,
// as gcc does (sigil then drops the out-of-line copy, unreferenced)
typedef struct Ref1 Ref1;
struct Ref1 { Ref1 *next; Obj *fn; int n; bool reach; };
static Ref1 *refs1;

static Ref1 *ref_of(Obj *fn) {
  for (Ref1 *r = refs1; r; r = r->next)
    if (r->fn == fn)
      return r;
  Ref1 *r = calloc(1, sizeof(Ref1));
  r->fn = fn;
  r->next = refs1;
  refs1 = r;
  return r;
}

static void count_refs(Node *n) {
  for (; n; n = n->next) {
    if (n->kind == ND_VAR && n->var && n->var->is_function)
      ref_of(n->var)->n++;
    count_refs(n->lhs); count_refs(n->rhs); count_refs(n->cond);
    count_refs(n->then); count_refs(n->els); count_refs(n->init);
    count_refs(n->inc); count_refs(n->body); count_refs(n->args);
    count_refs(n->cas_addr); count_refs(n->cas_old); count_refs(n->cas_new);
    count_refs(n->atomic_expr);
  }
}

static bool called_once(Obj *fn) {
  if (!fn->is_static || getenv("SIGCC_NOONCE"))
    return false;
  return ref_of(fn)->n == 1;
}

static bool inlinable(Obj *fn) {
  if (!fn->is_function || !fn->is_definition || !fn->body || fn->va_area || fn->is_noinline)
    return false;
  Type *rt = fn->ty->return_ty;
  if (rt->kind == TY_LDOUBLE)
    return false;
  for (Obj *v = fn->locals; v; v = v->next)
    if (v->ty->kind == TY_VLA || v->ty->kind == TY_LDOUBLE)
      return false;
  int n = count(fn->body);
  if (n >= 0 && called_once(fn))
    return true;
  return n >= 0 && n <= (fn->is_inline || (fn->is_static && loop_depth > 0)
                             ? INLINE_MAX_HINT : INLINE_MAX);
}

// ── copying a body ──────────────────────────────────────────────────────

typedef struct {
  Obj *caller;
  VarMap vars;
  NodeMap cases;
  LabelMap labels;
  Obj *result;       // NULL for a void function
  char *end;         // the label a return jumps to
} Clone;

static void grow(void ***from, void ***to, int *cap, int n) {
  if (n < *cap)
    return;
  *cap = *cap ? *cap * 2 : 16;
  *from = realloc(*from, *cap * sizeof(void *));
  *to = realloc(*to, *cap * sizeof(void *));
}

static Obj *map_var(Clone *c, Obj *v) {
  if (!v || !v->is_local)
    return v;
  for (int i = 0; i < c->vars.n; i++)
    if (c->vars.from[i] == v)
      return c->vars.to[i];
  return v;
}

static char *map_label(Clone *c, char *l) {
  if (!l)
    return NULL;
  for (int i = 0; i < c->labels.n; i++)
    if (!strcmp(c->labels.from[i], l))
      return c->labels.to[i];
  grow((void ***)&c->labels.from, (void ***)&c->labels.to, &c->labels.cap, c->labels.n);
  char *fresh = format("%s_i%d", l, ninline);
  c->labels.from[c->labels.n] = l;
  c->labels.to[c->labels.n++] = fresh;
  return fresh;
}

static Node *map_case(Clone *c, Node *n) {
  if (!n)
    return NULL;
  for (int i = 0; i < c->cases.n; i++)
    if (c->cases.from[i] == n)
      return c->cases.to[i];
  error_tok(n->tok, "internal error: a case outside its switch");
}

static Node *clone(Clone *c, Node *n);

static Node *clone_list(Clone *c, Node *n) {
  Node head = {0};
  Node *cur = &head;
  for (; n; n = n->next)
    cur = cur->next = clone(c, n);
  return head.next;
}

static Node *clone(Clone *c, Node *n) {
  if (!n)
    return NULL;
  if (n->kind == ND_RETURN) {
    // return v  ->  { r = v; goto end; }
    Node *b = mk(ND_BLOCK, n->tok);
    Node head = {0};
    Node *cur = &head;
    if (n->lhs) {
      Node *v = clone(c, n->lhs);
      if (c->result)
        cur = cur->next = mk_unary(ND_EXPR_STMT,
                                   mk_assign(mk_var(c->result, n->tok), v, n->tok), n->tok);
      else
        cur = cur->next = mk_unary(ND_EXPR_STMT, v, n->tok);
    }
    Node *g = mk(ND_GOTO, n->tok);
    g->unique_label = c->end;
    cur = cur->next = g;
    b->body = head.next;
    return b;
  }

  Node *d = calloc(1, sizeof(Node));
  *d = *n;
  d->next = NULL;
  d->lhs = clone(c, n->lhs);
  d->rhs = clone(c, n->rhs);
  d->cond = clone(c, n->cond);
  d->then = clone(c, n->then);
  d->els = clone(c, n->els);
  d->init = clone(c, n->init);
  d->inc = clone(c, n->inc);
  d->body = clone_list(c, n->body);
  d->args = clone_list(c, n->args);
  d->cas_addr = clone(c, n->cas_addr);
  d->cas_old = clone(c, n->cas_old);
  d->cas_new = clone(c, n->cas_new);
  d->atomic_expr = clone(c, n->atomic_expr);
  d->var = map_var(c, n->var);
  d->atomic_addr = map_var(c, n->atomic_addr);
  d->ret_buffer = map_var(c, n->ret_buffer);
  d->brk_label = map_label(c, n->brk_label);
  d->cont_label = map_label(c, n->cont_label);
  d->unique_label = map_label(c, n->unique_label);
  d->label = map_label(c, n->label);
  d->goto_next = NULL;

  if (n->kind == ND_CASE) {
    grow((void ***)&c->cases.from, (void ***)&c->cases.to, &c->cases.cap, c->cases.n);
    c->cases.from[c->cases.n] = n;
    c->cases.to[c->cases.n++] = d;
  }
  if (n->kind == ND_SWITCH) {
    // the cases are in the body, copied above: relink them
    Node head = {0};
    Node *cur = &head;
    for (Node *k = n->case_next; k; k = k->case_next)
      cur = cur->case_next = map_case(c, k);
    cur->case_next = NULL;
    d->case_next = head.case_next;
    d->default_case = map_case(c, n->default_case);
  }
  return d;
}

static Obj *new_local(Obj *caller, Obj *proto, char *name, Type *ty) {
  Obj *v = calloc(1, sizeof(Obj));
  if (proto)
    *v = *proto;
  v->name = name;
  v->ty = ty;
  v->is_local = true;
  if (!proto)
    v->align = ty->align;
  v->next = caller->locals;
  caller->locals = v;
  return v;
}

// the statement expression that stands for call n of fn, inside caller
static Node *expand(Obj *caller, Obj *fn, Node *call) {
  Clone c = {0};
  c.caller = caller;
  ninline++;
  c.end = format(".Linl%d", ninline);

  // the callee's locals (its parameters among them), fresh in the caller
  for (Obj *v = fn->locals; v; v = v->next) {
    grow((void ***)&c.vars.from, (void ***)&c.vars.to, &c.vars.cap, c.vars.n);
    c.vars.from[c.vars.n] = v;
    c.vars.to[c.vars.n++] = new_local(caller, v, v->name, v->ty);
  }
  Type *rt = fn->ty->return_ty;
  if (rt->kind != TY_VOID)
    c.result = new_local(caller, NULL, "", unqualified(rt));

  Token *tok = call->tok;
  Node head = {0};
  Node *cur = &head;
  // the arguments, left to right, into the parameters
  Node *a = call->args;
  for (Obj *p = params_of(fn); p; p = p->next, a = a->next) {
    Node *as = mk_assign(mk_var(map_var(&c, p), tok), a, tok);
    cur = cur->next = mk_unary(ND_EXPR_STMT, as, tok);
  }
  Node *ret = fn->body->kind == ND_BLOCK ? fn->body->body : NULL;
  if (ret && !ret->next && ret->kind == ND_RETURN && ret->lhs && c.result) {
    // `return e;` alone: the value is e itself, with no result slot or
    // jump (a condition then branches on e directly)
    cur = cur->next = mk_unary(ND_EXPR_STMT, clone(&c, ret->lhs), tok);
  } else {
    Node *body = clone(&c, fn->body);
    cur = cur->next = body;
    Node *end = mk(ND_LABEL, tok);
    end->unique_label = c.end;
    end->lhs = mk(ND_BLOCK, tok);
    cur = cur->next = end;
    if (c.result)
      cur = cur->next = mk_unary(ND_EXPR_STMT, mk_var(c.result, tok), tok);
  }

  Node *se = mk(ND_STMT_EXPR, tok);
  se->body = head.next;
  free(c.vars.from);
  free(c.vars.to);
  free(c.cases.from);
  free(c.cases.to);
  free(c.labels.from);
  free(c.labels.to);
  // the new nodes take their types as the parser's would
  for (Node *st = se->body; st; st = st->next)
    add_type(st);
  se->ty = call->ty;
  return se;
}

// ── the pass ────────────────────────────────────────────────────────────

static void inline_fn(Obj *fn);

static Obj *current;
static int body_size;

// the parameters, past chibicc's hidden buffer for a struct result of
// more than 16 bytes (the call passes none: sigil returns aggregates)
static Obj *params_of(Obj *fn) {
  Type *rt = fn->ty->return_ty;
  Obj *p = fn->params;
  if ((rt->kind == TY_STRUCT || rt->kind == TY_UNION) && rt->size > 16 && p && !*p->name)
    p = p->next;
  return p;
}

static void visit(Node *n);

static void visit_list(Node *n) {
  for (; n; n = n->next)
    visit(n);
}

static void visit(Node *n) {
  if (!n)
    return;
  bool loop = n->kind == ND_FOR || n->kind == ND_DO;
  loop_depth += loop;
  visit(n->lhs);
  visit(n->rhs);
  visit(n->cond);
  visit(n->then);
  visit(n->els);
  visit(n->init);
  visit(n->inc);
  visit_list(n->body);
  visit_list(n->args);
  visit(n->cas_addr);
  visit(n->cas_old);
  visit(n->cas_new);
  visit(n->atomic_expr);
  loop_depth -= loop;

  if (n->kind != ND_FUNCALL || n->lhs->kind != ND_VAR)
    return;
  Obj *callee = n->lhs->var;
  if (callee == current || callee->ty->kind != TY_FUNC || body_size > CALLER_MAX)
    return;
  // the callee as it is once its own calls are inlined
  inline_fn(callee);
  if (!inlinable(callee)) {
    if (getenv("SIGCC_INLDBG") && callee->is_definition && callee->body)
      fprintf(stderr, "inl no %s size %d in %s\n", callee->name, count(callee->body), current->name);
    return;
  }
  int nargs = 0, nparams = 0;
  for (Node *a = n->args; a; a = a->next)
    nargs++;
  for (Obj *p = params_of(callee); p; p = p->next)
    nparams++;
  if (nargs != nparams)
    return;
  int size = count(callee->body);
  body_size += size;
  Node *next = n->next;
  *n = *expand(current, callee, n);
  n->next = next;
}

// 0: not started, 1: in progress (a cycle stops here), 2: done
typedef struct Done Done;
struct Done {
  Done *next;
  Obj *fn;
  int state;
};
static Done *done;

static Done *state_of(Obj *fn) {
  for (Done *d = done; d; d = d->next)
    if (d->fn == fn)
      return d;
  Done *d = calloc(1, sizeof(Done));
  d->fn = fn;
  d->next = done;
  done = d;
  return d;
}

static void inline_fn(Obj *fn) {
  if (!fn->is_definition || !fn->body)
    return;
  Done *d = state_of(fn);
  if (d->state)
    return;
  d->state = 1;
  Obj *saved = current;
  int saved_size = body_size;
  int saved_depth = loop_depth;
  current = fn;
  loop_depth = 0;
  body_size = count(fn->body);
  if (body_size < 0)
    body_size = 0;
  visit(fn->body);
  current = saved;
  loop_depth = saved_depth;
  body_size = saved_size;
  d->state = 2;
}

// glibc's ctype macros call __ctype_b_loc() (and the tolower/toupper
// ones) for every character: a thread's tables do not move, and glibc
// declares them __attribute__((const)), which a compiler that is not GNU
// C never sees. In a function that calls one inside a loop, one call at
// the entry serves them all (gcc hoists them out of the loop)
static const char *ctype_locs[] = {
  "__ctype_b_loc", "__ctype_tolower_loc", "__ctype_toupper_loc",
};
static Obj *ctype_var[3];
static bool ctype_inloop[3];

static int ctype_loc(Node *n) {
  if (n->kind != ND_FUNCALL || n->args || n->lhs->kind != ND_VAR)
    return -1;
  for (int k = 0; k < 3; k++)
    if (!strcmp(n->lhs->var->name, ctype_locs[k]))
      return k;
  return -1;
}

static void ctype_scan(Node *n, int depth, bool rewrite) {
  for (; n; n = n->next) {
    int d = depth + (n->kind == ND_FOR || n->kind == ND_DO);
    ctype_scan(n->lhs, d, rewrite); ctype_scan(n->rhs, d, rewrite);
    ctype_scan(n->cond, d, rewrite); ctype_scan(n->then, d, rewrite);
    ctype_scan(n->els, d, rewrite); ctype_scan(n->init, depth, rewrite);
    ctype_scan(n->inc, d, rewrite); ctype_scan(n->body, d, rewrite);
    ctype_scan(n->args, d, rewrite);
    int k = ctype_loc(n);
    if (k < 0)
      continue;
    if (!rewrite) {
      ctype_inloop[k] |= d > 0;
    } else if (ctype_var[k]) {
      Node *next = n->next;
      Type *ty = n->ty;
      *n = *mk_var(ctype_var[k], n->tok);
      n->ty = ty;
      n->next = next;
    }
  }
}

static void ctype_hoist(Obj *fn) {
  if (!fn->body || fn->body->kind != ND_BLOCK || getenv("SIGCC_NOCTYPE"))
    return;
  for (int k = 0; k < 3; k++) {
    ctype_var[k] = NULL;
    ctype_inloop[k] = false;
  }
  ctype_scan(fn->body, 0, false);
  Node *pre = NULL;
  for (int k = 0; k < 3; k++) {
    if (!ctype_inloop[k])
      continue;
    // find one call to copy (any, the type is the function's result)
    Node *proto = NULL;
    Node *stack[256]; int sp = 0;
    stack[sp++] = fn->body;
    while (sp && !proto) {
      Node *n = stack[--sp];
      for (; n && !proto; n = n->next) {
        if (ctype_loc(n) == k) { proto = n; break; }
        Node *kids[] = {n->lhs, n->rhs, n->cond, n->then, n->els, n->init, n->inc, n->body, n->args};
        for (int j = 0; j < 9; j++)
          if (kids[j] && sp < 256)
            stack[sp++] = kids[j];
      }
    }
    if (!proto)
      continue;
    Obj *v = new_local(fn, NULL, "", proto->ty);
    Node *call = calloc(1, sizeof(Node));
    *call = *proto;
    call->next = NULL;
    Node *st = mk(ND_EXPR_STMT, proto->tok);
    st->lhs = mk_assign(mk_var(v, proto->tok), call, proto->tok);
    add_type(st->lhs);
    ctype_var[k] = v;
    st->next = pre;
    pre = st;
  }
  if (!pre)
    return;
  ctype_scan(fn->body, 0, true);
  Node *last = pre;
  while (last->next)
    last = last->next;
  last->next = fn->body->body;
  fn->body->body = pre;
}

// reached from the roots (non-static functions, data relocations): marks
// Ref1.reach, and leaves in Ref1.n the references from reached code
static void reach_refs(Obj *prog) {
  for (Ref1 *r = refs1; r; r = r->next)
    r->reach = false;
  for (bool chg = true; chg;) {
    chg = false;
    for (Ref1 *r = refs1; r; r = r->next)
      r->n = 0;
    for (Obj *fn = prog; fn; fn = fn->next) {
      bool root = !fn->is_function || !fn->is_static || fn->is_used || ref_of(fn)->reach;
      if (!root)
        continue;
      if (fn->is_function && fn->is_live && fn->body)
        count_refs(fn->body);
      // a pointer in data: never once
      for (Relocation *r = fn->rel; r; r = r->next)
        for (Obj *g = prog; g; g = g->next)
          if (g->is_function && g->name && *r->label && !strcmp(g->name, *r->label))
            ref_of(g)->n += 2;
    }
    for (Ref1 *r = refs1; r; r = r->next)
      if (r->n > 0 && !r->reach) {
        r->reach = true;
        chg = true;
      }
  }
}

void inline_calls(Obj *prog) {
  // references from dead statics do not count (mason's nearu/neard call
  // each other, their one caller compiled out: m0d's call in md is once)
  if (getenv("SIGCC_NOONCE"))
    for (Obj *fn = prog; fn; fn = fn->next) {
      if (fn->is_function && fn->body)
        count_refs(fn->body);
      for (Relocation *r = fn->rel; r; r = r->next)
        for (Obj *g = prog; g; g = g->next)
          if (g->is_function && g->name && *r->label && !strcmp(g->name, *r->label))
            ref_of(g)->n += 2;
    }
  else
    reach_refs(prog);
  for (Obj *fn = prog; fn; fn = fn->next)
    if (fn->is_function && fn->is_live
        && (!fn->is_static || fn->is_used || ref_of(fn)->reach || getenv("SIGCC_NOONCE")))
      inline_fn(fn);
  for (Obj *fn = prog; fn; fn = fn->next)
    if (fn->is_function && fn->is_live && fn->body)
      ctype_hoist(fn);
  // a static function the live code no longer reaches is not emitted:
  // every reference inlined, or only dead statics calling each other
  if (getenv("SIGCC_NOONCE"))
    return;
  reach_refs(prog);
  for (Obj *fn = prog; fn; fn = fn->next)
    if (fn->is_function && fn->is_static && fn->is_live && fn->body
        && !fn->is_used && !ref_of(fn)->reach)
      fn->is_live = false;
}
