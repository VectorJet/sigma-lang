# Attributes

An attribute is a `#[...]` marker before a declaration. It changes how the
compiler or linker treats that declaration. An unknown attribute is an
error.

## Table

| Attribute | Applies to | Effect |
|---|---|---|
| `#[foreign("C")]` | a function declaration | the body comes from C |
| `#[unsafe_ffi]` | a function | calls foreign code; checks the boundary |
| `#[packed]` | a store | removes the padding between fields |
| `#[c_enum]` | a store enum | keeps C enumerator values and aliases |
| `#[track_caller]` | a function | the caller's site is used for diagnostics |
| `#[unchecked]` | a function | disables the selected runtime checks |
| `#[noalias]` | a function returning a pointer | every call returns a fresh object |
| `#[zork ...]` | a declaration | library diagnostic metadata; see [Zork](zork.md) |

## Rules

- An attribute is part of the declaration's type where it changes the ABI.
  `#[foreign("C")]` means the C calling convention.
- `#[unsafe_ffi]` is required on a Sigma function that calls a `foreign`
  function, unless the function is already `@unsafe`.
- `#[c_enum]` is set by the C header importer. It permits two C enumerator
  names to share a value, which an ordinary Sigma enum rejects.
- `#[packed]` is the same layout as `store[packed]`. It sets the store's
  alignment to 1, so a packed value may be unaligned in an array.
- `#[track_caller]` makes a diagnostic or allocation report the caller's
  source location. It does not change the arguments.
- `#[unchecked]` removes the checks named by the build's options from one
  function. It is visible in the source and is not a global switch.
- `#[noalias]` is a promise. Two results of the function never point into
  the same object. A wrong promise is undefined behavior; the compiler does
  not check it.
- An attribute that does not apply to the declaration is an error.

## Example

```sigma compile
use[std::io];

#[foreign("C")]
func strlen[s: cstr] return[u64];

#[unsafe_ffi]
func text_len[s: cstr] return[u64] {
    return strlen[s];
}
```

> **Lowering.** `#[foreign("C")]` selects the C ABI and an external symbol.
> `#[unsafe_ffi]` is a checking marker and emits nothing. `#[noalias]`
> attaches a `prov` alias group to the returned pointer. `#[unchecked]`
> removes specific `chk` instructions from that function.

## Caller location

A panic inside a `#[track_caller]` function reports the site that called it,
not the line of the `panic`:

```sigma compile
#[track_caller]
func require_positive[n: i64] {
    if[n <= 0] { panic["value must be positive"]; };
}

#[track_caller]
func check[n: i64] {
    require_positive[n];
}

func main[] {
    check[1];
}
```

- The marker does not change the arguments or the ABI.
- When a `#[track_caller]` function calls another, the outer call site is
  kept, so the report names the original caller.
- A `?` propagation inside a tracked function keeps the same site.
- arm32 targets do not record the caller site.

## Syntax and placement

```text
attribute := "#[" name [ "(" argument { "," argument } ")" ] "]"
argument  := string | ident | integer
```

- An attribute comes before the declaration it changes, and before its
  modifiers: `#[foreign("C")] func ...`.
- Several attributes may precede one declaration. Their order does not
  matter unless one names the other.
- An attribute applies only to the declaration that follows it. To mark a
  module, use `defaults[...]` or `SIGMA.toml`.
- An unknown attribute name is an error (P001).
- An attribute on the wrong kind of declaration is an error. `#[c_enum]` on
  a function is rejected.
- An attribute argument must be a string or an identifier. Runtime
  expressions are not accepted.

## Details

| Attribute | Argument | Checked when |
|---|---|---|
| `#[foreign("C")]` | ABI name | declaration |
| `#[unsafe_ffi]` | none | every call |
| `#[packed]` | none | store layout |
| `#[c_enum]` | none | store layout |
| `#[track_caller]` | none | diagnostics |
| `#[unchecked]` | none | code generation |
| `#[noalias]` | none | optimization only |
| `#[zork ...]` | structured forms | declaration and interface |

- `#[foreign("C")]` on a declaration with a body is an error: the body
  belongs to C.
- `#[unsafe_ffi]` without a foreign call in the body is a warning, not an
  error. The marker states a capability, and an unused capability is
  harmless.
- `#[c_enum]` changes only the enum's accepted values; the backing width is
  still set by `store[enum, W]`.
- `#[track_caller]` is inherited by a `?` propagation in the function, so a
  trace points at the original caller.
- `#[unchecked]` does not silence a trap that another function performs; it
  removes only the checks in its own body.
