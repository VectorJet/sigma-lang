# Metaprogramming

Compile-time execution has two layers. Constant folding is automatic:
a pure function with compile-time arguments is evaluated during checking.
Metaprogramming is explicit: `@comptime` runs Sigma code, `@ast` builds
syntax, and reflection reads types. All of it runs before lowering, and
none of it remains in the program at run time.

## `@comptime`

```sigma
const N: i64 = @comptime {
    mut acc: i64 = 1;
    over[i = 2 until 11] { set acc = acc * i; };
    return acc;
};
```

- A block may contain bindings, loops, and pure calls. Its last expression
  or `return` is the compile-time value that replaces it.
- A block may not perform I/O or change runtime state. A `func` declared
  inside a block is S006.
- A `@comptime func` always evaluates at compile time, whatever its
  arguments. A call that needs a runtime value is S060.
- Recursion inside a `@comptime` function is S060; write the loop in a
  `@comptime` block instead.
- A block that returns a type may be used as a type expression.
- A block that returns an AST node is spliced into the program.

## Reflection

| Builtin | Returns |
|---|---|
| `@typeInfo[T]` | `{ name, kind, family, size, align }` |
| `@fieldNames[S]` | `array[str, N]` of a store's field names |
| `@fields[S]` | `array[FieldInfo, N]` of field descriptions |
| `@hasOp[T, "name"]` | `bool`: whether `T` declares op `name` |
| `@tagName[v]` | the active variant's name |
| `@typeName[v]` | the name of `v`'s type |
| `@line[]` | the current line |
| `@file[]` | the current file |

- These are compile-time values. They create no metadata at run time.
- `@hasOp` in an `if` condition folds per instance. The branch that does not
  apply is dropped before it is checked, so it may call ops that the type
  does not have.
- `@typeInfo[T].size` and `.align` equal `sizeof` and the type's alignment.
- `@typeName` in a generic body prints the bound type argument, not `T`.

## Code generation

`@ast { ... }` parses a block as Sigma and returns it as an AST node. An
`@ast` node returned from a `@comptime` context is spliced into the program,
and `(expr)` inside the block splices a compile-time value into it.

```sigma compile
@comptime func make_add[x: i64, y: i64] return[expr] {
    return @ast { x + y };
}

func main[] {
    expr r = make_add[10, 20];
    if[r == 30] { return; };
}
```

- The spliced tree must be well typed in its context; otherwise semantic
  analysis fails at the splice site.
- Splicing can produce an expression, a statement, or a whole function.
- Code generation is explicit in the source: a reader sees `@ast` where the
  program grows.

## Compiler events

A listener runs a generator when compilation reaches an event, and splices
what the generator returns.

| Form | Fires | Generator receives |
|---|---|---|
| `@comptime on[store] G;` | for each store the module declares | the store, as a type or as code |
| `@comptime on[func] G;` | for each function the module declares | the function, as code |
| `@comptime on[done] G;` | once every declaration is collected | `@decls[]` |
| `@comptime on[checked] G;` | once every body is checked | `@decls[]` |

```sigma run
use[std::io];

@placeholder func run_all[] return[i64];

func t_one[] return[i64] {
    io::print["one "];
    return 1;
}

func t_two[] return[i64] {
    io::print["two "];
    return 2;
}

func helper[] return[i64] {
    return 100;
}

@comptime func runner[] return[expr] {
    expr ds = @decls[];
    mut calls = @ast { };
    mut i: i64 = 0;
    limit[i < ds.len][i += 1] {
        expr nm = ds[i].name;
        if[ds[i].kind == "function" && nm.len > 2 && nm[0] == "t_"[0] && nm[1] == "t_"[1]] {
            expr f = ds[i];
            set calls = calls ++ @ast { set total += f[]; };
        };
    };
    return @ast {
        func run_all[] return[i64] {
            mut total: i64 = 0;
            calls;
            return total;
        }
    };
}

@comptime on[checked] runner;

func main[] {
    io::print[run_all[], "\n"];
}
```

```text expect=0
one two 3
```

- A listener sees its own module's events. `export @comptime on[...] G;`
  also sees every module that `use`s its module.
- Events fire for handwritten declarations only. Code a generator injected
  does not fire another listener.
- `on[checked]` is the last point at which code can be added. A function
  written before it exists uses `@placeholder func name[params] return[T];`.
  A listener fills the body. An unfilled placeholder is S106.
- An event word other than `store`, `func`, `done`, and `checked` is S110.
- `@decls[]` lists the declarations the listener can see. Each entry has a
  `name` and a `kind`, and a function entry is also callable code.
- `@ctx[]` is the immediate form: it asks the toolchain now instead of
  waiting for an event. See [Compile-time context](ctx.md).

## Embedded files

`@embedFile[path]` reads a file at compile time and returns its bytes as a
`str`. The path is relative to the project root and must stay inside it; an
absolute path or `..` is S006. A missing file is D039. The content becomes
`.rodata`; the file is not read at run time.

## Example

```sigma run title="Computing a constant at compile time"
use[std::io];

const FACT_10: i64 = @comptime {
    mut acc: i64 = 1;
    over[i = 2 until 11] { set acc = acc * i; };
    return acc;
};

func main[] {
    io::print[FACT_10, "\n"];
}
```

```text expect=0
3628800
```

> **Lowering.** Every `@comptime` result is a literal in the AST before
> sigIL is built. Reflection values are erased; `@fieldNames` and `@fields`
> produce arrays at compile time only. A spliced node lowers as if it had
> been written by hand.
