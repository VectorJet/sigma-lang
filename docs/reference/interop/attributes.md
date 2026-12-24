# Attributes

An attribute is a `#[...]` marker before a declaration. It changes how the
compiler or linker treats that declaration.

| Attribute | Applies to | Effect |
|---|---|---|
| `#[foreign("C")]` | a function without a body | the function comes from C |
| `#[unsafe_ffi]` | a function | may call `foreign` functions |
| `#[packed]` | a store | no padding between fields; alignment 1 |
| `#[c_enum]` | a `store[enum]` | variants may share a value, as in C |
| `#[track_caller]` | a function | a trap or panic inside names the caller's line |
| `#[unchecked]` | a function | removes the build's selected checks from its body |
| `#[noalias]` | a function returning a pointer | each call returns a new object |
| `#[zork ...]` | a declaration | diagnostic metadata; see [Zork](../toolchain/zork.md) |

## Rules

- An attribute applies to the declaration that follows it and comes before
  its modifiers. Several may stand in a row, in any order.
- An argument is a string, an identifier, or an integer.
- **An unknown attribute has no effect and is not reported.** Check the
  spelling.
- `#[unsafe_ffi]` is required on a function that calls a `foreign` function,
  unless the function is `@unsafe`.
- `#[packed]` is the same as `store[packed]`.
- `#[noalias]` is a promise the compiler does not check. A wrong one is
  undefined behavior.

## Calling C

```sigma compile
#[foreign("C")]
func strlen[s: cstr] return[u64];

#[unsafe_ffi]
func text_len[s: cstr] return[u64] {
    return strlen[s];
}
```

See [C interop](c-interop.md).

## The caller's place in a report

A `panic` in a `#[track_caller]` function reports the line that called it. If
that caller is marked too, the report names the outermost one:

```sigma compile
#[track_caller]
func require_positive[n: i64] {
    if[n <= 0] { panic["value must be positive"]; };
}

func main[] {
    require_positive[1];
}
```

arm32 targets do not record the caller.

> **Lowering.** `#[foreign("C")]` declares an external symbol. `#[unsafe_ffi]`
> emits nothing. `#[noalias]` gives the returned pointer its own `prov` alias
> group. `#[unchecked]` removes `chk` instructions.
