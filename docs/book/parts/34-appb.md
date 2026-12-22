# Appendix B: Reserved Words

The following words are reserved by the language. They cannot be used as
identifiers, store names, or type aliases. The list covers the keywords of
the assembly implementation and the design of the production compiler.

## B.1 Declarations and bindings

```
func      store     expr      op        const     mut
type      foreign   export    public    private   pure
readonly  unsafe    effect    errset    noescape  inout
own       isolated
```

`handle`, `with`, `resume` and `abort` (Section 17.9.5) are not reserved.

## B.2 Statements and control flow

```
if        elif      else      guard     limit     match
break     continue  return    halt      set       over
```

## B.3 Types and type constructors

```
func      closure   union     null      void
matrix    tensor    complex
```

The other built-in type names (`int`, `float`, `byte`, `bit`,
`bool`, `char`, `str`, `cstr`, `ptr`, `array`, `any`,
`rawptr`, `voidptr`, `sym`, `slice`, `rawslice`, `raw`, `tuple`, and the
meta-types `num`, `word`, `logical`, `container`, `callable`, `aggregate`,
`structype`, `optype`, `variable`) are not keywords, just as `i64` and `u8`
are not. In a type position they name the type. Elsewhere they are ordinary
names: `expr raw = ...`, a field `word`, a function `size[array]`. A value of
that name does not change the type (`expr str = 3; expr s: str = "x";`).
No store, alias or error set may take one of them as its name (P001).

## B.4 Literals and operators

```
true      false     null      infty     addr      deref
and       or        nor       xor       not       as
```

## B.5 Modules and visibility

```
use       public    private   export
```

## B.6 Contextual words

The following words have a meaning only inside one construct, and are
ordinary names everywhere else, as `test` and `bench` are (Section 27.11):

| Word | Its construct |
|---|---|
| `to`, `step`, `reverse` | the range of `over[...]` (Section 10.8.1) |
| `from` | `use[x from m]` (Section 18.5) and `return[T from a]` (Section 5.9.1) |
| `comptime` | the `@comptime` block, function, or `on[...]` form (Chapter 22) |
| `mode` | the `mode[...]` item (Section 18.3) |
| `base` | the `base[...]` statement (planned: Appendix D.5.5) |
| `take`, `swap` | `take[place]`, `swap[a, b]` (Section 5.10) |
| `wrt` | `grad[f wrt x]` (Section 21.4) |
| `derive`, `defaults` | the `derive[...]` and `defaults[...]` items |
| `timeline` | the `timeline { }` item |
| `pred`, `predicate`, `constraint`, `interface` | their declarations |

So `expr to = 4;`, a field named `mode`, and `over[i = 0 to to step step]`
are all valid. `of`, `size` and `range` are not reserved at all.

## B.7 Notes

- `::` separates module paths and module members (`std::io`,
  `io::out`); `.` accesses members of values and types (fields, ops,
  statics, variants). The left side of `::` is always a module
  (Section 18.5.1).
- The built-in type names (B.3) are reserved as names of types only: a
  value, field or function may use one, a store, alias or error set may not.
- `main` is a reserved entry-point name. It is declared like any other
  function, `func main[] { ... }` (Section 18.4).
- `set` is a statement keyword (Section 8.1.1); no op or function may be
  named `set`.
- `unknown` is not reserved: it is an internal type-inference sentinel
  that never appears in source (Section 4.8.2), so the word is free for
  user code.
