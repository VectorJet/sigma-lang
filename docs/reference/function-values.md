# Function values

A function name becomes a value when the expected type is `func[...]`. The
value is one code address. A closure is the two-word form; see
[Closures](closures.md).

## Syntax

```text
func-type := "func" "[" [ type { "," type } ] "]" "return" "[" type "]"
value     := function-name | "addr" "[" function-name "]"
call      := expr "[" [ arg { "," arg } ] "]"
```

## Rules

- `func[P...] return[R]` is a thin code pointer. Two function types are equal
  when their parameters and result are structurally equal.
- Assigning a function name to a `func` slot takes its address:
  `expr f: func[i64] return[i64] = twice;`. `addr[twice]` states it
  explicitly.
- Calling a `func` value is an indirect call. Calling a closure is a call
  through its code pointer with the environment as a hidden argument.
- A function value may be `null` only through `func[...] | null`; check it
  before a call.
- A `pure func` may be evaluated at compile time when its arguments are
  compile-time values. A call to an impure function cannot.
- A store `op` is a function whose first parameter is `self`. The op is not a
  free function value; take its address through the store only when the
  declaration allows it.
- Sigma uses the C ABI, so a `func` value and a C function pointer with the
  same signature interchange. A closure does not: its hidden environment
  argument has no C form.

## Example

```sigma run title="Passing a function as a value"
use[std::io];

func twice[x: i64] return[i64] {
    return x * 2;
}

func apply[f: func[i64] return[i64], x: i64] return[i64] {
    return f[x];
}

func main[] {
    expr f: func[i64] return[i64] = twice;
    io::print[apply[f, 21], " ", f[5], "\n"];
}
```

```text expect=0
42 10
```

> **Lowering.** A `func` value is `ptr(func)` in sigIL, one word. A direct
> call of a known function is a `call` to its symbol; a value call is an
> indirect `call` through the pointer. There is no closure environment.
