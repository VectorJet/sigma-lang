# Functions

A function has a name, bracketed parameters, an optional bracketed return
type, and a block body. Calls use the same brackets.

## Syntax

```text
func      := "func" name [ "[" T { "," T } "]" ] "[" param { "," param } "]"
             [ "return" "[" type "]" ] block
param     := name ":" type
call      := name "[" arg { "," arg } "]"
op        := "op" name "[" "self" ":" T { "," param } "]" [ "return" "[" type "]" ] block
```

## Rules

- Every parameter needs a type. The return type may be omitted when the body
  is one expression; that expression's type is the result.
- A body with no return value has type `void`. A non-void function must end
  every path with `return` or `halt` (S057).
- The last expression of a body, with no semicolon, is an implicit return.
- `func f[T][x: T]` is generic. T is bound by the call's argument types.
  Bounds restrict it: `T: num` allows arithmetic, `T: container` allows
  indexing.
- Generics are monomorphized: one concrete function per type argument set.
  There is no vtable and no runtime type argument.
- A `pure func` has no effects. A pure call with compile-time arguments folds
  at compile time.

## Example

```sigma run title="Defining and calling functions"
use[std::io];

func add[a: i64, b: i64] return[i64] {
    return a + b;
}

func twice[x: i64] return[i64] {
    x * 2
}

func main[] {
    io::print[add[2, 3], " ", twice[add[1, 1]], "\n"];
}
```

```text expect=0
5 4
```

A bound makes a function generic:

```sigma run title="A generic max"
use[std::io];

func max[T: num][a: T, b: T] return[T] {
    if[a > b] { return a; };
    return b;
}

func main[] {
    io::print[max[3, 9], " ", max[4, 2], "\n"];
}
```

```text expect=0
9 4
```

> **Lowering.** A call is a sigIL `call` to a direct symbol. A generic call is
> resolved and checked before lowering; the callee is emitted once per
> instantiation. Sigma uses the C ABI on every call: System V on x86-64,
> AAPCS64 on AArch64. `str` and slices are two words, passed in two
> registers. See [ABI](abi.md).

## Calls

- Arguments are evaluated left to right, then the callee runs. Sigma fixes
  the order; there is no unspecified order to reason about.
- A call is checked against the declaration. There are no overloads: a name
  in a scope names one callable. Generics produce one instance per type
  argument set.
- There are no default arguments and no Sigma variadic. A C variadic is
  allowed only in a `foreign` declaration and is called with the C ABI.
- Recursion is allowed. Depth is limited by the stack; a deep recursion can
  overflow it. The CTE interpreter has its own depth cap (S053).
- A call whose result is discarded and whose body is pure is W026.
- `return;` leaves a `void` function. `return expr;` must match the declared
  result exactly; there is no implicit conversion at the return.

## Purity and effects

- `pure func` has no side effects: no `set`, no I/O, no call to an impure
  function. A pure call with compile-time arguments folds during checking.
- `readonly` may read state but not write it. A call to a readonly function
  keeps its arguments alive for the duration of the call.
- `pred` is a pure predicate: it returns `bool` and folds when its argument
  is a compile-time value. A predicate is used in a refinement, not as a
  normal function.
- `effect` names an effect a function may produce. A `defaults[...]` block
  applies the same declaration to a whole module.
- Purity is checked, not inferred from the body alone. Marking a function
  `pure` and then calling `io::out` in it is S006.

## Ops

An `op` is a function owned by a store. Its first parameter is `self`, and a
call site writes `place.op[args]`. The op is selected by the receiver's type,
not by a runtime lookup.

```text
p.move[5, 3]        // op move[self: point, ...]
p.sum[]             // op sum[self: point] return[i64]
```

A `mut` field needs a `mut` instance. An op that takes `self: inout ptr[T]`
may change the receiver and invalidates views of it. An op that takes
`self: noescape ptr[T]` may read and may borrow, but may not keep it.

## Function values

- `addr[f]` produces a `func[P...] return[R]`. The value is one code
  address, with no environment.
- A function type lists parameter types only; parameter names are not part
  of it. `func[i64, i64] return[i64]` matches any two-`i64` function.
- Calling through a function value uses the same brackets as a direct call:
  `f[3, 4]`. The arguments are checked against the pointer's signature.
- A `func` value may be `null` only in a union. A call through a null value
  traps R002; a proof first is what avoids it.
- `func` values are ABI-compatible with C function pointers when the
  signature matches. See [ABI](abi.md).
- A closure is a different type. It carries an environment and does not
  convert to `func`; a zero-capture closure may be written where a `func` is
  expected only through the closure's own conversion.

## Instantiation

- A generic function is checked once per type argument set. `max[3, 9]`
  emits an `i64` instance; `max[0.5, 3.0]` emits an `f64` instance.
- The bound is checked at the call. A `T: num` argument must be a number; a
  store without the required op fails the bound (S050).
- Two calls with the same type arguments share one instance. The instance's
  symbol is internal to the module unless the function is exported.
- A recursive generic call with a type that grows at each step is not
  rejected by the checker; it fails at lowering or at the instantiation
  limit. Keep the type arguments finite.
- A generic body may use a `@hasOp` test to call an op that only some type
  arguments have; the branch that does not apply is dropped before checking.

## Return forms

| Form | Result |
|---|---|
| `return;` | `void` only |
| `return x;` | the declared type, exactly |
| last expression, no `;` | that expression's type |
| `return Err[e];` | the error half of `T!E` |
| `return Ok[x];` | the value half of `T!E` |

- A non-`void` function must return on every path (S057).
- The implicit last-expression form is a convenience for a one-expression
  body. It is not a different return type.
- `?` propagates an error from the enclosing function; the function's error
  type must include the propagated error.

A recursive function can use the implicit last-expression form:

```sigma run
use[std::io];

func fact[n: i64] return[i64] {
    if[n <= 1] {
        return 1;
    };
    n * fact[n - 1]
}

func main[] {
    io::print[fact[5], "\n"];
}
```

```text expect=0
120
```

The expression after the `if` has no semicolon, so it is the return value.
The `if` arm still needs its explicit `return`; a block has no value.
