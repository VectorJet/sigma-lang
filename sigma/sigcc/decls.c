// --emit-decls: dumps what a C translation unit declares, in a stable
// line-oriented format that the Sigma frontend reads to import a C header
// (Sigma book 26.4.3). The layout numbers come from the same Type records
// that sigil_backend.c lowers from, so an imported struct and the code
// sigcc generates for it agree.
//
// Records, one per line (a struct or union is a block ending in "end"):
//
//   sigcc-decls 1 target=<amd64|arm64|rv64>
//   struct|union <id> size=<n> align=<n> [packed] [flex]
//     field <name|-> <type> <offset> [bits <bit-offset> <width>]
//   end
//   struct|union <id> opaque
//   enum <id> <i32|u32|...>
//   enumconst <name> <type> <value>
//   typedef <name> <type>
//   func <name> <type> [static] [inline] [def]
//   var <name> <type> [static] [def]
//   const <name> int <value> | const <name> f32|f64 <value> | const <name> str "<text>"
//   macro <name> obj [<body>] | macro <name> fn(<p>,...) [<body>]
//   skip <kind> <name> <reason>
//
// A type is: void bool char i8 u8 i16 u16 i32 u32 i64 u64 i128 u128 f32 f64,
// ptr(T), arr(N,T), fn(R,P...[,...]), struct(id), union(id) or enum(id).
// A tag with no name gets the id $1, $2, ... in order of first use. Each
// struct, union and enum is defined before the first record that uses it.
//
// Things sigIL cannot represent (long double by value, thread-local
// variables, variable-length arrays) become "skip" records instead of being
// dropped; a reader treats every record that mentions a skipped struct or
// union as skipped too.
//
// Macros come after the declarations, in definition order. An object-like
// macro that is a constant expression is also given as a "const" record.
// "macro" records carry the unexpanded body and are what a function-like
// macro is imported from. Names starting with "__" are left out.

#include "sigcc.h"
#include <inttypes.h>

typedef struct {
  Type *ty;
  char *name;
} TagName;

static TagName *tags;
static int ntags, tags_cap;
static Type **done;
static int ndone, done_cap;
static int anon_count;
static FILE *out;

// Set when a type being spelled cannot be imported.
static bool bad;

static Type *root(Type *ty) {
  while (ty->origin)
    ty = ty->origin;
  return ty;
}

static void add_tag(Type *ty, char *name) {
  if (ntags == tags_cap) {
    tags_cap = tags_cap ? tags_cap * 2 : 64;
    tags = realloc(tags, tags_cap * sizeof(TagName));
  }
  tags[ntags].ty = ty;
  tags[ntags++].name = name;
}

// The id of a struct, union or enum: its tag, else a fresh $N.
static char *tag_id(Type *ty) {
  ty = root(ty);
  for (int i = 0; i < ntags; i++)
    if (tags[i].ty == ty)
      return tags[i].name;
  char *name = format("$%d", ++anon_count);
  add_tag(ty, name);
  return name;
}

static bool is_done(Type *ty) {
  for (int i = 0; i < ndone; i++)
    if (done[i] == ty)
      return true;
  return false;
}

static char *spell(Type *ty, bool byval);

static char *tok_text(Token *tok) {
  return strndup(tok->loc, tok->len);
}

// Defines a struct, union or enum the first time it is used.
static void define_tag(Type *ty) {
  ty = root(ty);
  if (is_done(ty))
    return;
  if (ndone == done_cap) {
    done_cap = done_cap ? done_cap * 2 : 64;
    done = realloc(done, done_cap * sizeof(Type *));
  }
  done[ndone++] = ty;

  char *id = tag_id(ty);

  if (ty->kind == TY_ENUM) {
    const char *base = ty->size == 8
      ? (ty->is_unsigned ? "u64" : "i64")
      : (ty->is_unsigned ? "u32" : "i32");
    fprintf(out, "enum %s %s\n", id, base);
    return;
  }

  char *kw = ty->kind == TY_UNION ? "union" : "struct";
  if (ty->size < 0) {
    fprintf(out, "%s %s opaque\n", kw, id);
    return;
  }

  bool saved = bad;
  bad = false;
  char *body = "";
  for (Member *m = ty->members; m; m = m->next) {
    char *ms = spell(m->ty, true);
    char *name = m->name ? tok_text(m->name) : "-";
    if (m->is_bitfield)
      body = format("%s  field %s %s %d bits %d %d\n", body, name, ms,
                    m->offset, m->bit_offset, m->bit_width);
    else
      body = format("%s  field %s %s %d\n", body, name, ms, m->offset);
  }
  bool member_bad = bad;
  bad = saved;

  if (member_bad) {
    fprintf(out, "skip %s %s longdouble\n", kw, id);
    return;
  }
  fprintf(out, "%s %s size=%d align=%d%s%s\n%send\n", kw, id, ty->size,
          ty->align, ty->is_packed ? " packed" : "",
          ty->is_flexible ? " flex" : "", body);
}

// Spells a type. byval is false below a pointer, where long double is just
// an address and needs no support.
static char *spell(Type *ty, bool byval) {
  switch (ty->kind) {
  case TY_VOID:
    return "void";
  case TY_BOOL:
    return "bool";
  case TY_CHAR:
    if (root(ty) == ty_char)
      return "char";
    return ty->is_unsigned ? "u8" : "i8";
  case TY_SHORT:
    return ty->is_unsigned ? "u16" : "i16";
  case TY_INT:
    return ty->is_unsigned ? "u32" : "i32";
  case TY_LONG:
    return ty->is_unsigned ? "u64" : "i64";
  case TY_INT128:
    return ty->is_unsigned ? "u128" : "i128";
  case TY_FLOAT:
    return "f32";
  case TY_DOUBLE:
    return "f64";
  case TY_LDOUBLE:
    if (byval)
      bad = true;
    return "f80";
  case TY_ENUM:
    define_tag(ty);
    return format("enum(%s)", tag_id(ty));
  case TY_STRUCT:
  case TY_UNION:
    define_tag(ty);
    return format("%s(%s)", ty->kind == TY_UNION ? "union" : "struct",
                  tag_id(ty));
  case TY_PTR:
    return format("ptr(%s)", spell(ty->base, false));
  case TY_ARRAY:
    return format("arr(%d,%s)", ty->array_len < 0 ? 0 : ty->array_len,
                  spell(ty->base, byval));
  case TY_FUNC: {
    char *s = format("fn(%s", spell(ty->return_ty, true));
    for (Type *p = ty->params; p; p = p->next)
      s = format("%s,%s", s, spell(p, true));
    if (ty->is_variadic)
      s = format("%s,...", s);
    return format("%s)", s);
  }
  case TY_VLA:
    bad = true;
    return "vla";
  }
  unreachable();
}

// Spells a type for a record named name; on failure writes the skip record
// and returns NULL.
static char *spell_record(char *kind, char *name, Type *ty) {
  bad = false;
  char *s = spell(ty, true);
  if (bad) {
    fprintf(out, "skip %s %s longdouble\n", kind, name);
    return NULL;
  }
  return s;
}

static void emit_decl(GlobalDecl *d) {
  // __sigcc_builtins.h's names; a tag of theirs is defined when used
  if (!strncmp(d->name, "__builtin_", 10))
    return;
  if (d->is_tag) {
    if (d->tag)
      define_tag(d->tag);
    return;
  }

  if (d->enum_ty) {
    char *t = spell(d->enum_ty, true);
    if (d->enum_ty->is_unsigned)
      fprintf(out, "enumconst %s %s %" PRIu64 "\n", d->name, t, (uint64_t)d->enum_val);
    else
      fprintf(out, "enumconst %s %s %" PRId64 "\n", d->name, t, d->enum_val);
    return;
  }
  if (d->type_def) {
    char *t = spell_record("typedef", d->name, d->type_def);
    if (t)
      fprintf(out, "typedef %s %s\n", d->name, t);
    return;
  }
  Obj *v = d->var;
  if (!v)
    return;
  if (v->is_function) {
    char *t = spell_record("func", d->name, v->ty);
    if (t)
      fprintf(out, "func %s %s%s%s%s\n", d->name, t,
              v->is_static ? " static" : "", v->is_inline ? " inline" : "",
              v->is_definition ? " def" : "");
    return;
  }
  if (v->is_tls) {
    fprintf(out, "skip var %s tls\n", d->name);
    return;
  }
  char *t = spell_record("var", d->name, v->ty);
  if (t)
    fprintf(out, "var %s %s%s%s\n", d->name, t, v->is_static ? " static" : "",
            v->is_definition || v->is_tentative ? " def" : "");
}

// The source text of a token line, as written.
static char *line_text(Token *tok) {
  char *s = "";
  bool first = true;
  for (; tok && tok->kind != TK_EOF; tok = tok->next) {
    s = format("%s%s%.*s", s, first || !tok->has_space ? "" : " ", tok->len,
               tok->loc);
    first = false;
  }
  return s;
}

static void print_string(char *s, int len) {
  fputc('"', out);
  for (int i = 0; i < len; i++) {
    unsigned char c = s[i];
    if (c == '"' || c == '\\')
      fprintf(out, "\\%c", c);
    else if (c >= 32 && c < 127)
      fputc(c, out);
    else
      fprintf(out, "\\x%02x", c);
  }
  fputc('"', out);
}

// Tries to give an object-like macro's value as a constant.
static bool emit_const(MacroDef *m, char *text) {
  jmp_buf trap;
  jmp_buf *saved = error_trap;
  error_trap = &trap;
  bool ok = false;

  if (!setjmp(trap)) {
    Token *tok = tokenize(new_file(format("<macro %s>", m->name), 1,
                                   format("%s\n", text)));
    tok = preprocess(tok);

    // optional parentheses and sign around a floating-point literal
    Token *t = tok;
    bool neg = false;
    int depth = 0;
    while (t->kind != TK_EOF && (equal(t, "(") || equal(t, "-") || equal(t, "+"))) {
      if (equal(t, "("))
        depth++;
      else if (equal(t, "-"))
        neg = !neg;
      t = t->next;
    }
    Token *num = t;
    if (t->kind == TK_NUM && (t->ty->kind == TY_FLOAT || t->ty->kind == TY_DOUBLE ||
                                 t->ty->kind == TY_LDOUBLE)) {
      t = t->next;
      while (depth > 0 && equal(t, ")")) {
        depth--;
        t = t->next;
      }
      if (depth == 0 && t->kind == TK_EOF) {
        long double v = neg ? -num->fval : num->fval;
        // always a decimal point, so the value reads as a float literal
        char *txt = format("%.17Lg", v);
        if (!strchr(txt, '.') && !strchr(txt, 'n') && !strchr(txt, 'i')) {
          char *e = strchr(txt, 'e');
          txt = e ? format("%.*s.0%s", (int)(e - txt), txt, e) : format("%s.0", txt);
        }
        fprintf(out, "const %s %s %s\n", m->name,
                num->ty->kind == TY_FLOAT ? "f32" : "f64", txt);
        ok = true;
      }
    } else if (tok->kind == TK_STR && tok->next->kind == TK_EOF) {
      fprintf(out, "const %s str ", m->name);
      print_string(tok->str, tok->ty->array_len - 1);
      fputc('\n', out);
      ok = true;
    } else if (tok->kind != TK_EOF) {
      int64_t v;
      if (eval_const_tokens(tok, &v)) {
        fprintf(out, "const %s int %ld\n", m->name, (long)v);
        ok = true;
      }
    }
  }
  error_trap = saved;
  return ok;
}

static void emit_macro(MacroDef *m) {
  if (!strncmp(m->name, "__", 2))
    return;
  char *text = line_text(m->body);

  if (m->is_objlike) {
    emit_const(m, text);
    fprintf(out, "macro %s obj%s%s\n", m->name, *text ? " " : "", text);
    return;
  }
  char *ps = "";
  for (int i = 0; i < m->nparams; i++)
    ps = format("%s%s%s", ps, i ? "," : "", m->params[i]);
  fprintf(out, "macro %s fn(%s)%s%s\n", m->name, ps, *text ? " " : "", text);
}

void emit_decls(FILE *o, char *target) {
  out = o;
  fprintf(out, "sigcc-decls 1 target=%s\n", target);

  GlobalDecl *decls = global_decls();
  for (GlobalDecl *d = decls; d; d = d->next)
    if (d->is_tag && d->tag)
      add_tag(root(d->tag), d->name);

  for (GlobalDecl *d = decls; d; d = d->next)
    emit_decl(d);
  for (MacroDef *m = source_macros(); m; m = m->next)
    emit_macro(m);
}
