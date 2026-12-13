# Syntax extensions

`syntax` declares a new form of the language. A pattern matches the source,
a generator builds the replacement AST, and the result is checked like
handwritten code. The form exists only in the module that declares or
imports it.

## Syntax

```text
extension := "syntax" ( "stmt" | "expr" | "item" ) [ pattern ] "=>" generator ";"
pattern   := word { "[" name ":" capture [ "," "*" ] "]" }
capture   := "ident" | "expr" | "block" | "code" | "type"
generator := "@comptime" "func" name "[" params "]" "return" "[" "expr" "]" block
```

## Rules

- `stmt`, `expr`, and `item` state where the new form may appear. A `stmt`
  form is used where a statement goes; an `item` form where a declaration
  goes.
- A pattern is a sequence of literal words and captures. `"["` and `"]"` in
  a pattern match those tokens. `name: ident` captures one identifier,
  `cond: expr` one expression, `body: block` one block.
- `xs: expr,*` captures a comma-separated list of expressions. `fs: ident,*`
  captures a list of identifiers.
- The generator's parameters are compile-time values: an `ident` or `expr`
  capture is a node, and a `block` or `code` capture is a list of statements.
- `return[expr]` means the generator returns an AST node. Return the node
  from `@ast { ... }`.
- A name capture used inside `@ast` as `(name)` splices the name. A field
  access `self.(field)` splices the field name.
- `@ast` nodes concatenate with `++` inside compile-time code. This is the
  one place `++` is supported; on arrays it is S006.
- Bindings introduced by a generator are hygienic: a `repeat` counter in the
  expansion does not capture or change the caller's `i`.
- Only a form declared in the current module or imported with `use` is
  recognized. An unknown form is P037 with the expected forms.
- A form with no pattern is a procedural form: the generator takes a
  `parser` value and drives the compiler's parser through it. This is for a
  grammar that a pattern cannot state.
- A syntax form is compile-time only. It emits no runtime dispatch and no
  table.

## Example

```sigma run title="Defining new syntax"
use[std::io];

// A statement form the language does not have.
syntax stmt unless "[" cond: expr "]" body: block => unless_impl;
@comptime func unless_impl[cond: expr, body: code] return[expr] {
    return @ast {
        if[!(cond)] {
            body;
        };
    };
}

// An expression form over any number of arguments.
syntax expr max_of "(" xs: expr,* ")" => max_impl;
@comptime func max_impl[xs: code] return[expr] {
    mut acc = xs[0];
    mut k: i64 = 1;
    limit[k < xs.len][k += 1] {
        expr x = xs[k];
        set acc = @ast { larger[acc, x] };
    };
    return acc;
}

func larger[a: i64, b: i64] return[i64] {
    if[a > b] {
        return a;
    };
    return b;
}

func main[] {
    unless[2 > 3] {
        io::print["small ", max_of(3, 9, 4), "\n"];
    };
}
```

```text expect=0
small 9
```

An item form can declare several items. This fragment is checked, not run:

```sigma compile
syntax item flags name: ident "{" fs: ident,* "}" => flags_impl;

@comptime func flags_impl[name: code, fs: code] return[expr] {
    mut out = @ast { };
    mut v: i64 = 1;
    mut k: i64 = 0;
    limit[k < fs.len][k += 1] {
        expr f = fs[k];
        set out = out ++ @ast {
            const (f): i64 = v;
        };
        set v = v * 2;
    };
    return out;
}
```

## Procedural forms

A form with no pattern is procedural. The generator receives a `parser`
cursor and reads the form with the compiler's own parser. Use it when a
pattern cannot state the grammar.

| Method | Reads | Gives |
|---|---|---|
| `p.ident[]`, `p.expr[]`, `p.type[]` | a name, an expression, a type | code |
| `p.block[]`, `p.stmt[]` | a block, a statement | code |
| `p.expect["t"]`, `p.expect_word["w"]` | a token or a word | nothing; P037 when absent |
| `p.at["t"]`, `p.at_word["w"]` | nothing | `bool` |
| `p.done[]` | nothing | `bool`: the form is fully read |

A procedural form reads words the rest of the language does not reserve. It
cannot turn text into code: every node it builds comes from the parser, and
all of it is checked where it lands.

```sigma run
use[std::io];

syntax item machine => parse_machine;

@comptime func parse_machine[p: parser] return[expr] {
    expr name = p.ident[];
    p.expect["{"];
    mut consts = @ast { };
    mut steps  = @ast { };
    mut n: i64 = 0;
    limit[!p.at["}"]] {
        expr from = p.ident[];
        p.expect["->"];
        expr to = p.ident[];
        p.expect[";"];
        set consts = consts ++ @ast { const (from): i64 = n; };
        set steps  = steps ++ @ast { if[s == from] { return to; }; };
        set n += 1;
    };
    p.expect["}"];
    return consts ++ @ast {
        func (name)_next[s: i64] return[i64] { steps; return s; }
    };
}

machine light {
    red -> green;
    green -> amber;
    amber -> red;
}

func main[] {
    mut s: i64 = red;
    mut k: i64 = 0;
    limit[k < 4][k += 1] {
        if[k > 0] { io::print[" "]; };
        io::print[s];
        set s = light_next[s];
    };
    io::print["\n"];
}
```

```text expect=0
0 1 2 0
```

- The extent is decided by brackets before the parse function runs. A
  statement form runs to its `;`. An item form ends after its first balanced
  block or at a `;`. An expression form ends at a `;`, a `,`, or a closing
  bracket that is not its own.
- A token left unread is P037. So is a token that `expect` does not find.
- An exported form is used as `m::form` after `use[m]`, or by name after
  `use[form from m]`. Its generator is called in the module that declares it.
- A form with no pattern is not a second parser. It may only read what the
  cursor methods give it.

> **Lowering.** A syntax form is expanded during parsing and checking; by
> lowering, only the generated nodes remain. A statement form is replaced in
> place, an expression form by its node, and an item form by the declarations
> it returns. The expansion has normal symbols and normal code.
