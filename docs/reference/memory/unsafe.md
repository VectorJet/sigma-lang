# The unsafe boundary

Some operations are not statically safe: raw pointer access, reinterpreting
bits, rebuilding a slice from parts, and volatile access. They are allowed
only inside an `@unsafe` function or block.

Detailed description: [`@unsafe`](../concepts/unsafe.md).

## Syntax

```text
unsafe-func  := "@unsafe" "func" name ...
unsafe-block := "@unsafe" block
bitcast      := "bitcast" "[" expr "," type "]"
view         := "view" "[" ptr "," count "]"
raw-deref    := "deref" "[" rawptr [ "," type ] "]"
volatile     := "volatile_load" "[" ptr "]" | "volatile_store" "[" ptr "," expr "]"
```

## Rules

- `@unsafe` marks a function or a block. Calling an unsafe function from
  safe code is S006; wrap the call in an `@unsafe` block.
- `@unsafe` is visible in the source and in the build. There is no implicit
  unsafe mode. `-C unsafe-pointers` makes every function unsafe, and that
  choice is part of the build configuration.
- `bitcast[x, T]` reinterprets the bits of `x` as `T`. The two types must be
  the same size. It does not convert values.
- `view[p, n]` builds a `slice[T]` from a pointer and a count. The
  programmer promises that `n` elements are readable.
- `deref[r, T]` reads a `rawptr` at width `sizeof(T)` and warns W015 when the
  width differs from the pointee.
- `volatile_load` and `volatile_store` are never removed or reordered by
  the optimizer. Use them for hardware registers and memory shared with a
  device.
- An unsafe block does not turn off bounds checks on arrays and slices, and
  does not disable arithmetic overflow checks.

## Example

```sigma run title="Reinterpreting bits with bitcast"
use[std::io];

@unsafe func bits[x: f64] return[u64] {
    return bitcast[x, u64];
}

func main[] {
    @unsafe {
        io::print[bits[1.0], "\n"];
    };
}
```

```text expect=0
4607182418800017408
```

> **Lowering.** `bitcast` is a sigIL `bitcast` of the same-width value.
> `view` builds the `{ ptr, len }` aggregate. A raw dereference is a plain
> `load`. A volatile access is a load or store the optimizer must keep.

## The capability

- `@unsafe { ... }` opens a block where raw operations are allowed. It grants a
  capability that ends at the block's closing `}`.
- `@unsafe func` requires the capability at the call site. A safe function
  cannot call it without an `@unsafe` block.
- `-C unsafe-pointers` grants the raw-pointer capability to a whole build.
  The flag is visible in the command line or `SIGMA.toml`.
- The capability does not disable bounds checks, overflow checks, or the
  escape rules. Each check has its own switch.
- An `@unsafe` block does not silence a diagnostic about a type or a name.
  It only permits the raw operations named in the section above.

## Operations

| Operation | Needs `@unsafe` | Check |
|---|---|---|
| read or write `rawptr[T]` | yes | none |
| convert `voidptr` to `ptr[T]` | yes | alignment |
| `bitcast[v, T]` | yes | same width |
| `view[p, n]` | yes | none |
| `volatile_load[p]` | yes | none |
| `volatile_store[p, v]` | yes | none |
| `deref[p, T]` with a wider type | no | W015 |
| index an array or slice | no | R001 |

- `bitcast` requires the source and result to have the same size. A
  different size is S068.
- `view[p, n]` builds a slice from a pointer and a length. It checks
  nothing; the caller owns the proof.
- A volatile load or store is not reordered or removed by the optimizer. It
  is still not atomic; use an atomic operation for a shared value.
- A raw pointer has no provenance. The escape checker cannot follow it, so
  keeping one beyond its storage is undefined behavior.

## Wrapping unsafe code

- Put the raw operation in one small function or op, and give the safe
  wrapper a contract (`pre[...]`, `post[...]`) that states the assumption.
- The wrapper's parameters should be safe types (`slice[T]`, `ptr[T]`) so
  the caller does not need the capability.
- Document why the operation is sound: alignment, length, aliasing, and
  lifetime. A comment that says only "unsafe" is not a proof.
- A wrapper that returns a pointer must keep the provenance of its input.
  Do not return a pointer into a local temporary.

## A safe wrapper over a slice view

```sigma run
use[std::io];

@unsafe func bits[x: f64] return[u64] {
    return bitcast[x, u64];
}

@unsafe func total[p: noescape ptr[i64], n: i64] return[i64] {
    expr s = view[p, n];
    mut t: i64 = 0;
    over[i = 0 until s.len] {
        set t += s[i];
    };
    return t;
}

@unsafe func peek[r: noescape rawptr] return[i64] {
    return deref[r, i64];
}

func low_byte[p: noescape ptr[i64]] return[u8] {
    return deref[p, u8];
}

func main[] {
    expr xs: array[i64, 3] = [1, 2, 3];
    @unsafe {
        io::print[
            bits[1.0],
            " ",
            total[addr[xs[0]], 3],
            " ",
        ];
        mut seven: i64 = 7;
        io::print[peek[addr[seven] as rawptr], " "];
    };
    io::print[low_byte[addr[xs[0]]], "\n"];
}
```

```text expect=0
4607182418800017408 6 7 1
```

- `view[p, n]` builds a slice from a safe pointer and a count. Its element
  type comes from the pointer.
- `deref[r, i64]` reads a `rawptr` at the width of `i64`.
- `deref[p, u8]` on a `ptr[i64]` reads one byte and warns W015. The read is
  safe in the sense that the pointer is valid; the width is the programmer's
  choice.
