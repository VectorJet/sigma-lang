# Derive and generators

`derive[G]` runs a compile-time generator `G` on the store that follows it.
The generator returns an AST node, and the declarations it builds are checked
like handwritten code. Name splicing with `(field)` lets one generator serve
many fields.

## Syntax

```text
derive     := "derive" "[" generator "]" store
generator  := "@comptime" "func" name "[" "T" "]" "return" "[" "expr" "]" block
splice     := "(" expr ")"                    // inside @ast
make-store := "@make_store" "[" tuple "]"     // a type
make-enum  := "@make_enum" "[" tuple "]"      // a type
```

## Rules

- `derive[G]` applies to the next `store` declaration. The store must follow
  it; a trailing `derive` is a parse error.
- `G` is a `@comptime` function with one type parameter and `return[expr]`.
  It returns an `@ast` node holding declarations.
- The generated declarations are inserted into the store's module and
  checked. A type error in generated code points at the `derive` line.
- A generator may be generic over field names: `func get_(field)` inside
  `@ast` splices the name, and `self.(field)` splices the field access.
- `@make_store[Fields]` builds a store type from a compile-time tuple of
  `(name, type)` pairs. `@make_enum[Names]` builds an enum from names. The
  result is a type, usable as a type alias.
- A `@comptime` block can call a generator and return its node, which splices
  at the block's position.
- Generated code has no special privileges. It cannot bypass the checker,
  the escape rules, or the ABI.
- A generator that returns a non-AST value is S062.

## Example

```sigma run title="Deriving a function for a store"
use[std::io];

@comptime func Describe[T] return[expr] {
    return @ast {
        func describe[obj: T] return[i64] {
            return obj.age * 2;
        }
    };
}

derive[Describe]
store person {
    age: i64;
}

func main[] {
    io::print[describe[person[age = 21]], "\n"];
}
```

```text expect=0
42
```

A generator may build more than one declaration and may name fields:

```sigma compile
store user {
    name: str;
    age: i64;
}

@comptime func generate_getter[T][field: str] return[expr] {
    return @ast {
        func get_(field)[self: T] return[str] {
            return self.(field);
        }
    };
}

@comptime {
    generate_getter[user]["name"];
};
```

> **Lowering.** Derivation happens before lowering: the generated nodes join
> the AST, are checked, and then lower like any other function. The
> `@comptime` generator itself emits no code. A generated op or function has
> a normal symbol and a normal body.
