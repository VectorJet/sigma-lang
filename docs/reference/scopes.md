# Scopes

A scope owns the names declared in it. A block is a scope. A function body is
a scope. A module is the outermost scope.

## Syntax

```text
block     := "{" { statement } "}"
global    := ( "expr" | "const" | "mut" ) name [ ":" type ] "=" expr ";"
```

## Rules

- A name is visible from its declaration to the end of its scope.
- An inner block may shadow an outer name. The inner binding hides the outer
  one until the block ends; the outer name is not changed.
- A block may stand alone as a statement. Its names end with the block.
- A module-level `expr` or `mut` is a global with static storage. A
  module-level `const` must fold at compile time.
- Global initializers run before `main`, in declaration order. A global that
  depends on another module's initializer runs after that module.
- A local is destroyed at the end of its scope. A `defer` registered in the
  scope runs first, in reverse order.
- A pointer or borrow may not outlive the scope that owns its storage
  (S012). The compiler proves this; there is no runtime check.
- Loop bodies are scopes. Each pass creates new locals; a `defer` in the body
  runs at the end of that pass.

## Example

```sigma run title="Shadowing in a block"
use[std::io];

expr GLOBAL: i64 = 5;

func main[] {
    expr x = 2;
    {
        expr x = 9;
        io::print[x, " "];
    };
    io::print[GLOBAL + x, "\n"];
}
```

```text expect=0
9 7
```

> **Lowering.** A scope is a sigIL block for locals and a lifetime for
> stack slots. Globals live in `.data` or `.bss`. Shadowing renames the inner
> binding during checking, so the inner `x` is a different slot.

## Lookup order

A value name resolves in this order, and the first match wins:

1. Locals of the current block, including loop variables.
2. Parameters of the enclosing function or op, including `self`.
3. Captured names of the current closure, listed in its capture list.
4. Top-level names of the module: functions, constants, globals.
5. Selectively imported names: `use[name from path]`.
6. Nothing: C020.

A type name resolves in this order:

1. Built-in type constructors: `array`, `ptr`, `func`, `int`, ...
2. Type aliases and store names of the module.
3. Selectively imported type names.

A full import (`use[std::io]`) binds only the namespace head `io`. Its
members are reached as `io::print`, never unqualified. A selective import
(`use[println from std::io]`) binds the name itself.

## Name spaces

| Space | Holds |
|---|---|
| Value | functions, ops, constants, globals, locals, variants used as values |
| Type | stores, type aliases, error sets, interface names |
| Module | the heads bound by `use` |

A type `Point` and a variable `Point` may coexist. Two functions with one
name in one module cannot (C040/D024). A field is not injected into the
function scope: write `self.x` or `p.x`.

## Shadowing rules

- Shadowing an outer local is allowed and warns W023.
- A local may shadow a global, a function name, or a selective import.
- A parameter may not be redeclared in the function's outermost block; that
  block is the parameter scope (C020).
- A `match` arm opens a scope for its bindings. Two arms may use the same
  binding name.
- A `limit` init variable lives in the loop's scope, not the enclosing one:
  `over[i = 0 until 3] {}` leaves no `i` after the loop.
- A closure capture is a new binding, not a reference to the outer slot.
  Shadowing after the capture does not change what the closure sees.
