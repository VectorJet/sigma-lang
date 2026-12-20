#include "sigcc.h"

// Round n up to a multiple of align.
int align_to(int n, int align) {
  return (n + align - 1) / align * align;
}

Type *ty_void = &(Type){TY_VOID, 1, 1};
Type *ty_bool = &(Type){TY_BOOL, 1, 1};

// Plain char is signed on x86-64 and unsigned on AArch64 (see
// configure_host_target in main.c), so `signed char` is a distinct type.
Type *ty_char = &(Type){TY_CHAR, 1, 1};
Type *ty_schar = &(Type){TY_CHAR, 1, 1};
Type *ty_short = &(Type){TY_SHORT, 2, 2};
Type *ty_int = &(Type){TY_INT, 4, 4};
Type *ty_long = &(Type){TY_LONG, 8, 8};

Type *ty_uchar = &(Type){TY_CHAR, 1, 1, true};
Type *ty_ushort = &(Type){TY_SHORT, 2, 2, true};
Type *ty_uint = &(Type){TY_INT, 4, 4, true};
Type *ty_ulong = &(Type){TY_LONG, 8, 8, true};

Type *ty_int128 = &(Type){TY_INT128, 16, 16};
Type *ty_uint128 = &(Type){TY_INT128, 16, 16, true};

Type *ty_float = &(Type){TY_FLOAT, 4, 4};
Type *ty_double = &(Type){TY_DOUBLE, 8, 8};
Type *ty_ldouble = &(Type){TY_LDOUBLE, 16, 16};

static Type *new_type(TypeKind kind, int size, int align) {
  Type *ty = calloc(1, sizeof(Type));
  ty->kind = kind;
  ty->size = size;
  ty->align = align;
  return ty;
}

bool is_integer(Type *ty) {
  TypeKind k = ty->kind;
  return k == TY_BOOL || k == TY_CHAR || k == TY_SHORT ||
         k == TY_INT  || k == TY_LONG || k == TY_ENUM || k == TY_INT128;
}

bool is_flonum(Type *ty) {
  return ty->kind == TY_FLOAT || ty->kind == TY_DOUBLE ||
         ty->kind == TY_LDOUBLE;
}

bool is_numeric(Type *ty) {
  return is_integer(ty) || is_flonum(ty) || ty->kind == TY_COMPLEX;
}

// _Complex T: two T, real part first, aligned as T (C11 6.2.5p13)
Type *complex_of(Type *elem) {
  static Type *made[3];
  int k = elem->kind == TY_FLOAT ? 0 : elem->kind == TY_LDOUBLE ? 2 : 1;
  if (!made[k]) {
    Type *ty = calloc(1, sizeof(Type));
    ty->kind = TY_COMPLEX;
    ty->celem = k == 0 ? ty_float : k == 2 ? ty_ldouble : ty_double;
    ty->size = 2 * ty->celem->size;
    ty->align = ty->celem->align;
    made[k] = ty;
  }
  return made[k];
}

bool is_compatible(Type *t1, Type *t2) {
  if (t1 == t2)
    return true;

  if (t1->origin)
    return is_compatible(t1->origin, t2);

  if (t2->origin)
    return is_compatible(t1, t2->origin);

  if (t1->kind != t2->kind)
    return false;

  switch (t1->kind) {
  case TY_CHAR:
  case TY_SHORT:
  case TY_INT:
  case TY_LONG:
    return t1->is_unsigned == t2->is_unsigned;
  case TY_FLOAT:
  case TY_DOUBLE:
  case TY_LDOUBLE:
    return true;
  case TY_COMPLEX:
    return t1->celem->kind == t2->celem->kind;
  case TY_PTR:
    return is_compatible(t1->base, t2->base);
  case TY_FUNC: {
    if (!is_compatible(t1->return_ty, t2->return_ty))
      return false;
    if (t1->is_variadic != t2->is_variadic)
      return false;

    Type *p1 = t1->params;
    Type *p2 = t2->params;
    for (; p1 && p2; p1 = p1->next, p2 = p2->next)
      if (!is_compatible(p1, p2))
        return false;
    return p1 == NULL && p2 == NULL;
  }
  case TY_ARRAY:
    if (!is_compatible(t1->base, t2->base))
      return false;
    return t1->array_len < 0 && t2->array_len < 0 &&
           t1->array_len == t2->array_len;
  }
  return false;
}

Type *copy_type(Type *ty) {
  Type *ret = calloc(1, sizeof(Type));
  *ret = *ty;
  ret->origin = ty;
  return ret;
}

// ty, volatile-qualified. An array's qualifier is its elements' (C11
// 6.7.3p9). A struct or union has one volatile version, shared: one made
// while the type is incomplete is completed with it (sync_volatile).
Type *volatile_of(Type *ty) {
  if (ty->is_volatile || ty->kind == TY_FUNC)
    return ty;
  if (ty->kind == TY_ARRAY || ty->kind == TY_VLA) {
    Type *ret = copy_type(ty);
    ret->base = volatile_of(ty->base);
    return ret;
  }
  if (ty->kind != TY_STRUCT && ty->kind != TY_UNION) {
    Type *ret = copy_type(ty);
    ret->is_volatile = true;
    return ret;
  }
  if (!ty->volatile_ty) {
    ty->volatile_ty = calloc(1, sizeof(Type));
    sync_volatile(ty);
  }
  return ty->volatile_ty;
}

// a struct or union was completed: its volatile version too
void sync_volatile(Type *ty) {
  Type *v = ty->volatile_ty;
  if (!v)
    return;
  *v = *ty;
  v->origin = ty;
  v->is_volatile = true;
  v->volatile_ty = NULL;
}

// the type of a value read from an lvalue of type ty (C11 6.3.2.1p2)
Type *unqualified(Type *ty) {
  while (ty->is_volatile && ty->origin)
    ty = ty->origin;
  if (!ty->is_volatile)
    return ty;
  ty = copy_type(ty);
  ty->is_volatile = false;
  return ty;
}

// does an object of type ty hold anything volatile?
bool has_volatile(Type *ty) {
  if (ty->is_volatile)
    return true;
  if (ty->kind == TY_ARRAY)
    return has_volatile(ty->base);
  if (ty->kind == TY_STRUCT || ty->kind == TY_UNION)
    for (Member *m = ty->members; m; m = m->next)
      if (has_volatile(m->ty))
        return true;
  return false;
}

Type *pointer_to(Type *base) {
  Type *ty = new_type(TY_PTR, 8, 8);
  ty->base = base;
  ty->is_unsigned = true;
  return ty;
}

Type *func_type(Type *return_ty) {
  // The C spec disallows sizeof(<function type>), but
  // GCC allows that and the expression is evaluated to 1.
  Type *ty = new_type(TY_FUNC, 1, 1);
  ty->return_ty = return_ty;
  return ty;
}

Type *array_of(Type *base, int len) {
  Type *ty = new_type(TY_ARRAY, base->size * len, base->align);
  ty->base = base;
  ty->array_len = len;
  return ty;
}

Type *vla_of(Type *base, Node *len) {
  Type *ty = new_type(TY_VLA, 8, 8);
  ty->base = base;
  ty->vla_len = len;
  return ty;
}

Type *enum_type(void) {
  return new_type(TY_ENUM, 4, 4);
}

Type *struct_type(void) {
  return new_type(TY_STRUCT, 0, 1);
}

static Type *get_common_type(Type *ty1, Type *ty2) {
  // `c ? p : q` points to a type with the qualifiers of both (C11 6.5.15p6)
  if (ty1->base)
    return pointer_to(ty2->base && ty2->base->is_volatile ? volatile_of(ty1->base) : ty1->base);

  if (ty1->kind == TY_FUNC)
    return pointer_to(ty1);
  if (ty2->kind == TY_FUNC)
    return pointer_to(ty2);

  // a complex operand: complex of the wider part type (C11 6.3.1.8)
  if (ty1->kind == TY_COMPLEX || ty2->kind == TY_COMPLEX) {
    Type *a = ty1->kind == TY_COMPLEX ? ty1->celem : ty1;
    Type *b = ty2->kind == TY_COMPLEX ? ty2->celem : ty2;
    if (!is_flonum(a))
      a = ty_float;
    if (!is_flonum(b))
      b = ty_float;
    return complex_of(get_common_type(a, b));
  }
  if (ty1->kind == TY_LDOUBLE || ty2->kind == TY_LDOUBLE)
    return ty_ldouble;
  if (ty1->kind == TY_DOUBLE || ty2->kind == TY_DOUBLE)
    return ty_double;
  if (ty1->kind == TY_FLOAT || ty2->kind == TY_FLOAT)
    return ty_float;

  if (ty1->size < 4)
    ty1 = ty_int;
  if (ty2->size < 4)
    ty2 = ty_int;

  if (ty1->size != ty2->size)
    return (ty1->size < ty2->size) ? ty2 : ty1;

  if (ty2->is_unsigned)
    return ty2;
  return ty1;
}

// For many binary operators, we implicitly promote operands so that
// both operands have the same type. Any integral type smaller than
// int is always promoted to int. If the type of one operand is larger
// than the other's (e.g. "long" vs. "int"), the smaller operand will
// be promoted to match with the other.
//
// This operation is called the "usual arithmetic conversion".
static void usual_arith_conv(Node **lhs, Node **rhs) {
  Type *ty = get_common_type((*lhs)->ty, (*rhs)->ty);
  *lhs = new_cast(*lhs, ty);
  *rhs = new_cast(*rhs, ty);
}

void add_type(Node *node) {
  if (!node || node->ty)
    return;

  add_type(node->lhs);
  add_type(node->rhs);
  add_type(node->cond);
  add_type(node->then);
  add_type(node->els);
  add_type(node->init);
  add_type(node->inc);

  for (Node *n = node->body; n; n = n->next)
    add_type(n);
  for (Node *n = node->args; n; n = n->next)
    add_type(n);

  switch (node->kind) {
  case ND_ADD: case ND_SUB: case ND_MUL: case ND_DIV: case ND_MOD:
  case ND_BITAND: case ND_BITOR: case ND_BITXOR: case ND_SHL: case ND_SHR:
  case ND_EQ: case ND_NE: case ND_LT: case ND_LE: case ND_NEG:
  case ND_BITNOT: case ND_NOT: case ND_LOGAND: case ND_LOGOR:
    // the parser lowers + - * / % and unary - on GNU vectors (vec_binary)
    if ((node->lhs && node->lhs->ty && node->lhs->ty->is_vector) ||
        (node->rhs && node->rhs->ty && node->rhs->ty->is_vector))
      error_tok(node->tok, "this operator is not supported on GNU vectors");
    break;
  default:
    break;
  }

  switch (node->kind) {
  case ND_NUM:
    node->ty = ty_int;
    return;
  case ND_ADD:
  case ND_SUB:
  case ND_MUL:
  case ND_DIV:
  case ND_MOD:
  case ND_BITAND:
  case ND_BITOR:
  case ND_BITXOR:
    usual_arith_conv(&node->lhs, &node->rhs);
    node->ty = node->lhs->ty;
    return;
  case ND_CONJ:
    node->ty = node->lhs->ty;
    return;
  case ND_REAL:
  case ND_IMAG: {
    Type *t = node->lhs->ty;
    node->ty = t->kind != TY_COMPLEX ? t : t->is_volatile ? volatile_of(t->celem) : t->celem;
    return;
  }
  case ND_NEG: {
    Type *ty = get_common_type(ty_int, node->lhs->ty);
    node->lhs = new_cast(node->lhs, ty);
    node->ty = ty;
    return;
  }
  case ND_ASSIGN:
    if (node->lhs->ty->kind == TY_ARRAY)
      error_tok(node->lhs->tok, "not an lvalue");
    if (node->lhs->ty->kind != TY_STRUCT)
      node->rhs = new_cast(node->rhs, unqualified(node->lhs->ty));
    node->ty = unqualified(node->lhs->ty);
    return;
  case ND_EQ:
  case ND_NE:
  case ND_LT:
  case ND_LE:
    usual_arith_conv(&node->lhs, &node->rhs);
    node->ty = ty_int;
    return;
  case ND_FUNCALL:
    node->ty = node->func_ty->return_ty;
    return;
  case ND_NOT:
  case ND_LOGOR:
  case ND_LOGAND:
    node->ty = ty_int;
    return;
  case ND_BITNOT:
  case ND_SHL:
  case ND_SHR: {
    // the integer promotions apply to the (left) operand: u8 << 8 is an
    // int shift. chibicc's x86 code computed in 64-bit registers, where
    // the missing promotion did not show; sigIL computes at the type.
    Type *ty = get_common_type(ty_int, node->lhs->ty);
    node->lhs = new_cast(node->lhs, ty);
    node->ty = ty;
    return;
  }
  case ND_VAR:
  case ND_VLA_PTR:
    node->ty = node->var->ty;
    return;
  case ND_COND:
    if (node->then->ty->kind == TY_VOID || node->els->ty->kind == TY_VOID) {
      node->ty = ty_void;
    } else if (node->then->ty->kind == TY_STRUCT || node->then->ty->kind == TY_UNION) {
      // Both operands have the same struct or union type. The usual
      // arithmetic conversions do not apply (and would turn a struct smaller
      // than int into an int).
      node->ty = node->then->ty;
    } else {
      usual_arith_conv(&node->then, &node->els);
      node->ty = node->then->ty;
    }
    return;
  case ND_COMMA:
    node->ty = node->rhs->ty;
    return;
  case ND_MEMBER:
    // a member of a volatile struct is volatile
    node->ty = node->lhs->ty->is_volatile ? volatile_of(node->member->ty) : node->member->ty;
    return;
  case ND_ADDR: {
    Type *ty = node->lhs->ty;
    if (ty->kind == TY_ARRAY)
      node->ty = pointer_to(ty->base);
    else
      node->ty = pointer_to(ty);
    return;
  }
  case ND_DEREF:
    if (!node->lhs->ty->base)
      error_tok(node->tok, "invalid pointer dereference");
    // GNU C: "*p" of a void pointer is a void lvalue, for sizeof (1),
    // "&*p" and "(void)*p"

    node->ty = node->lhs->ty->base;
    return;
  case ND_STMT_EXPR:
    if (node->body) {
      Node *stmt = node->body;
      while (stmt->next)
        stmt = stmt->next;
      if (stmt->kind == ND_EXPR_STMT) {
        node->ty = stmt->lhs->ty;
        return;
      }
    }
    error_tok(node->tok, "statement expression returning void is not supported");
    return;
  case ND_LABEL_VAL:
    node->ty = pointer_to(ty_void);
    return;
  case ND_CAS:
    add_type(node->cas_addr);
    add_type(node->cas_old);
    add_type(node->cas_new);
    node->ty = ty_bool;

    if (node->cas_addr->ty->kind != TY_PTR)
      error_tok(node->cas_addr->tok, "pointer expected");
    if (node->cas_old->ty->kind != TY_PTR)
      error_tok(node->cas_old->tok, "pointer expected");
    return;
  case ND_EXCH:
    if (node->lhs->ty->kind != TY_PTR)
      error_tok(node->cas_addr->tok, "pointer expected");
    node->ty = node->lhs->ty->base;
    return;
  }
}
