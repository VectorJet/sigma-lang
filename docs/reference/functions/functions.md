# Functions

A function has a name, bracketed parameters, an optional bracketed return
type, and a block body. Calls use the same brackets.

## Syntax

```text
func      := { modifier } "func" name [ "[" T { "," T } "]" ] "[" [ param { "," param } ] "]"
             [ "return" "[" type "]" ] block
param     := name ":" [ "noescape" | "inout" | "own" ] type
modifier  := "pure" | "readonly" | "isolated" | "private" | "export" | ...
call      := name [ "[" type { "," type } "]" ] "[" [ arg { "," arg } ] "]"
```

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

## Results

| Form | Result |
|---|---|
| `return x;` | `x`, which must be [assignable](../types/assignability.md) to the return type |
| last expression, no `;` | that expression |
| `return;` | none; only in a function without a return type |
| `return Ok[x];`, `return Err[e];` | the two halves of `T!E` |

- A function without `return[T]` returns `void`.
- A function with a return type must end every path in `return`, `halt`, or a
  last expression (S057).
- Return several values as a tuple or a store.

## Calls

- Arguments are evaluated left to right, then the function runs.
- One name is one function: there is no overloading. There are no default
  arguments and no variadic functions, except in a `foreign` declaration.
- Functions may call each other in any order of declaration, and themselves.
  The stack limits the depth.
- A bare call statement may drop a result. Dropping the result of a call
  without effects is W026.

## Parameter modes

| Parameter | The function |
|---|---|
| `x: T` | may read it. Numbers are copied; a [store](../types/stores.md) refers to the caller's |
| `x: slice[T]`, `x: str` | views the caller's data and does not keep it |
| `x: mut slice[T]` | may change the elements |
| `x: noescape ptr[T]` | uses the pointer during the call only |
| `x: inout ptr[T]` | has exclusive access during the call and may release what is behind it |
| `x: own T`, `x: own ptr[T]` | takes ownership; the caller loses the value |

A parameter cannot be assigned. Bind it to a `mut` first. See
[Memory](../memory/memory.md) and [Ownership](../memory/ownership.md).

## Modifiers

| Modifier | Meaning |
|---|---|
| `pure` | no effects; a call with compile-time arguments folds |
| `readonly` | may read state, may not write it |
| `isolated` | touches no mutable global; needed for [threads](../std/concurrency.md) |
| `@unsafe` | the caller must be in `@unsafe` code |
| `@comptime` | runs during compilation only |
| `private`, `internal`, `export` | [visibility](../basics/modules.md#visibility) |

Modifiers are checked: a `pure` function that writes is an error. See
[Effects](../correctness/effects.md).

## Ops

An `op` is a function declared inside a store. `place.op[args]` calls it with
the place as `self`. The type of the place selects the op at compile time.
See [Stores](../types/stores.md).

## Generic functions

The first brackets after the name may hold type parameters, as in
`func max[T: num][a: T, b: T]`. See [Generics](generics.md).

> **Lowering.** A call is a sigIL `call` to a symbol. Sigma uses the C ABI on
> every call: System V on x86-64, AAPCS64 on AArch64. `str` and slices are two
> words, passed in two registers. See [ABI](../interop/abi.md).
