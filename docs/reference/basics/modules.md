# Modules

A file is a module. `use` imports a module by its path from the project root.
The path has no `.sig` suffix and uses `::` for `/`.

## Syntax

```text
use       := "use" "[" ( module-path | name "from" module-path ) "]"
module-path := name { "::" name }
```

## Rules

- `use[std::io]` binds the module name `io`. Its names are then
  `io::print`, `io::println`, `io::readln`.
- `use[println from std::io]` binds `println` alone. It does not bind `io`.
- An import is not transitive. A module sees what it names, not what its
  imports name.
- `use` is resolved at compile time. It has no runtime cost and creates no
  runtime object.
- A file with `func main` is a program. A file without `main` is a library
  module: it can be imported and type-checked, but not run alone.
- Modules compile separately. A change to one module recompiles its
  importers, not the whole program.

## Example

A selective import binds one name:

```sigma run title="Calling an imported function"
use[println from std::io];

func twice[x: i64] return[i64] {
    return x * 2;
}

func main[] {
    println[["twice ", twice[4]]];
}
```

```text expect=0
twice 8
```

A library module has no `main`. It compiles on its own:

```sigma compile
use[std::io];
use[println from std::io];

func twice[x: i64] return[i64] {
    return x * 2;
}
```

> **Lowering.** Each module becomes one sigIL unit with its own symbols.
> `use` is a compile-time binding; a cross-module call is an ordinary
> direct `call`. Data an importer reads from a `const` arrives as a literal
> in the module interface, so its initializer does not run again.

## Visibility

| Marker | Who may use the declaration |
|---|---|
| none | every module that imports this one |
| `private` | this module only |
| `internal` | modules of the same package |
| `export` | every module; it also marks the stable interface |

- Using a private name from another module is C040.
- `export` changes no access rule. It records that the name is meant for
  others: `sigc doc` lists exported names, and with `--public` the unmarked
  ones too.
- A store's fields and ops follow the same rule. `private b: i64` and
  `private op f` can be used only in the module that declares the store. A
  private field with a default can still be left out by other modules.
- A public function may take or return a private store. An importer can
  pass such a value along but cannot name its type.
- `export use[...]` makes an imported name part of this module, as `std::io`
  does with `println`.

```sigma compile
export func twice[x: i64] return[i64] {
    return helper[x];
}

private func helper[x: i64] return[i64] {
    return x * 2;
}
```

## The module interface

A compiled module has an interface file, `.sigi`. It holds the signatures of
its functions and ops, its stores, aliases, error sets, and interfaces, the
values of its constants, and the names it re-exports. An importer reads the
interface, not the source.

- A change to the interface recompiles the importers. A change inside a
  function body does not.
- A generic function is in the interface as a whole, since each use makes a
  new instance of it.

## Module initialization

- A module's top-level `expr` and `mut` initializers run once, before
  `main`, in declaration order.
- An imported module initializes before the module that imports it. The
  order between two independent modules is the build's order.
- A `const` initializer runs at compile time and is not part of the runtime
  order.
- Initialization of a module happens once per program, not once per import.

## Execution modes

The default mode is `classic`: a root has `main` and no top-level
statements. A top-level statement in a classic module is C047. Write
`mode[mixed];` to allow top-level statements, or `mode[functional];` to
have no `main` and start at a timeline.

- `mode[mixed]` allows top-level initializers and `main`. The initializers
  run before `main`, in dependency order.
- `mode[functional]` has no top-level statements and no `main`; the timeline
  is the entry. See [Hooks and timelines](timeline.md).
- A module without `main` is a library in any mode.
- The mode is checked at the module boundary, so a functional module cannot
  gain a statement from an import.

## Forms of `use`

| Form | Binds | Access |
|---|---|---|
| `use[std::io]` | the head `io` | `io::print` |
| `use[println from std::io]` | `println` | unqualified |
| `use[a, b from m]` | `a` and `b` | unqualified |
| `use[println from std::io as say]` | `say` | unqualified |
| `use[std::io as io2]` | the head `io2` | `io2::print` |
| `use[json with alloc]` | the head `json`, limited to `alloc` | `json::parse` |
| `export use[...]` | the imported name, re-exported | through this module |

- A selective import injects one name. A conflict with an existing name in
  the same namespace is D024.
- A full import does not inject its members. `print[...]` without the `io::`
  prefix is C020.
- `::` is the module separator; `.` is member access on a value. `io.print`
  is C063 with a fix-it to `::`.
- An alias must be a plain identifier and must not collide with another
  namespace binding.

## Capability imports

`with` after an import lists the effects ([Effects](../correctness/effects.md#effect-sets))
the module may have on this module's behalf.

```sigma
use[std::io with io];

func main[] { io::print["ok\n"]; }
```

- Using code of the module that does more is C066, however deep the call that
  does it. The error shows the chain of calls.
- `with none` grants nothing. `state` needs no grant: a module's globals are
  its own. What the importer passes in is not charged to the module.
- An import without `with` is unrestricted. After `defaults[capabilities];`
  it is C067.
- The check is about source code and costs nothing at run time. It is not a
  sandbox for a module that uses `@unsafe` to deceive it.

## Cycles and libraries

- Two modules may `use` each other. They are then checked and compiled as one
  group.
- A module without `main` is a library. It checks and produces an interface
  and an object, and the linker includes it only when something calls it.
- `--library` keeps the output as a library; a manifest (`--lib`) names its
  exports.
- A program has at most one `main` across all linked modules (C023).
