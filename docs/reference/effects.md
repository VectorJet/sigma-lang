# Effects and purity

A declaration may state what it does to the world. The checker uses that
statement: a pure call may fold at compile time, and a caller may assume a
`readonly` call changes nothing.

## Markers

| Marker | Meaning |
|---|---|
| `pure` | no writes, no I/O, no impure call; folds with CTV arguments |
| `readonly` | reads state but writes nothing |
| `effect[NAME]` | the function may perform the named effect |
| `@unsafe` | the function needs the unsafe capability |
| `defaults[NAME]` | applies a declaration to a module's functions |

## Rules

- `pure func` may not `set`, call an impure function, or perform I/O. A
  violation is S006 at the offending statement.
- A pure call with compile-time arguments folds during checking. A pure call
  with runtime arguments emits ordinary code; purity is a permission, not a
  requirement to fold.
- `readonly` may read a global or a store field. It may not write. Two
  `readonly` calls with the same arguments return the same value if nothing
  else wrote in between.
- An effect name is an identifier and is not drawn from a fixed list. `effect[io]` states
  that a call may read or write I/O. A caller that requires a pure callee
  rejects it.
- `defaults[...]` at module scope applies markers to the module's functions,
  so a group of declarations need not repeat them.
- An `op` may be pure, readonly, or effectful. Its `self` mode is separate:
  `inout` means it may change the receiver.
- Purity is not inferred from the body for a public declaration. State it,
  and the checker enforces it.
- `@unsafe` is a capability and is separate from effects. A pure function cannot call an
  unsafe function without the capability, and the unsafe block makes the
  cost visible.

> **Lowering.** Markers are compile-time facts. They select folding and
> checking; they emit no code and add no field. A pure instantiation of a
> generic is shared only when the body is identical for the type arguments.

## Combinations

| Declaration | May read | May write | May do I/O | Folds with CTV |
|---|---|---|---|---|
| plain `func` | yes | yes | yes | no |
| `readonly func` | yes | no | no | no |
| `pure func` | no | no | no | yes |
| `pure readonly func` | yes | no | no | no |
| `effect[io] func` | yes | yes | yes | no |
| `@unsafe func` | yes | yes | yes | no |

- A `pure` marker is the strongest claim. Do not add it to a function that
  reads a global; the checker rejects the read.
- `readonly` and `effect` may combine with each other only when the effect
  is not a write. `effect[io]` already includes I/O, so a `readonly` with
  `effect[io]` is contradictory and rejected.
- `@unsafe` is a capability requirement, not permission to skip the effect
  rules. An unsafe function may still be `pure` if it only does raw reads.

## Callers and instantiation

- A pure function may call only pure functions. A readonly function may
  call pure and readonly functions.
- A generic instantiation keeps the declaration's marker. `id[T]` marked
  `pure` is pure for every `T`, and a type argument's ops do not change that.
- An op's marker is checked at the call through the receiver's type. A pure
  op called on a type whose implementation writes is a contradiction the
  checker rejects at the call.
- `defaults[pure]` applies to every function in the module that has no
  marker of its own. A function with a marker keeps it.
- An effect name that no code produces is allowed; it is a declaration, not
  a registry entry.
