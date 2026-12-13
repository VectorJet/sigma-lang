# Visibility

A declaration is exported from its module when it is marked `export`.
Everything else is private to the module. There is no package-private middle
level.

## Syntax

```text
export := "export" ( "func" | "store" | "type" | "const" | "use" ) ...
private := "private" ( "func" | "store" | "type" | "const" ) ...
```

## Rules

- `export` makes a name part of the module interface. An importer may use it
  with `module::name` or a selective `use`.
- An unmarked declaration is private. `private` states the default
  explicitly; it is never required.
- A private name is not visible to an importer, even through a qualified
  path. The compiler reports C020.
- `export use[...]` re-exports an imported name, as `std::io` does for
  `println`.
- A module's interface (`.sigi`) records its exported names and types. A
  change to an export changes the interface and recompiles importers.
- `public` is accepted as a visibility marker for a declaration that is part
  of a public interface in the book's model. The current module system keys
  on `export`.
- A store's fields are visible with the store when it is exported. A private
  op is not callable from another module.

## Example

This is a library module. It has one export and one private helper.

```sigma compile
use[std::io];

export func twice[x: i64] return[i64] {
    return helper[x];
}

private func helper[x: i64] return[i64] {
    return x * 2;
}
```

> **Lowering.** Export controls the module interface, not the symbol table
> alone. A private function may still get a local symbol in sigIL; an
> importer has no declaration for it, so it cannot call it.

## What the interface holds

- Exported functions, with their signatures and parameter modes.
- Exported stores, their fields, and their ops' signatures.
- Exported type aliases, error sets, and interfaces.
- Exported constants, as compile-time values.
- Re-exported names from `export use[...]`.

A body is not in the interface. A generic function is in the interface as a
scheme; its instances are emitted in the defining module.

## Rules for members

- Exporting a store does not export a private op. A private op is callable
  only inside the module (C018 from outside).
- A field is visible with the store. There is no per-field visibility.
- An exported function whose parameter type is a private store is a
  leak: an importer cannot name the parameter type. The checker reports it
  (S050).
- A private type may appear in a private function's signature. It is not in
  the interface.
- `export const` is materialized in the interface as a value. A change to
  its initializer changes the interface and recompiles importers.
- `export use[std::io]` re-exports the namespace head; `export use[println
  from std::io]` re-exports one name.

## Example of a leak

```sigma compile
use[std::io];

store secret {
    n: i64;
}

export func reveal[s: secret] return[i64] {
    return s.n;
}
```

An importer sees `reveal` but cannot name `secret`, so the export is
rejected. Make the store `export`, or change the parameter to a public type.
