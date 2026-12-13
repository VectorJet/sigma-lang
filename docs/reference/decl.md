# Declarations in English

`@decl` writes declarations as English sentences. The compiler parses the
sentences into ordinary declarations, so the same names, types, and checks
apply.

## Syntax

```text
decl-block := "@decl" block
decl-spec  := "@decl" string declaration
```

A block holds sentences. Each sentence ends with a full stop. A sentence may
continue on the next line.

| Sentence | Declares |
|---|---|
| `Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).` | a store |
| `Bytes is another name for an owned mutable slice of bytes.` | a type alias |
| `LIMIT is a constant: a signed 64-bit integer equal to 3, known at compile time.` | a constant |
| `count is a mutable signed 64-bit integer equal to 0.` | a binding |
| `area is a function that takes w (a signed 64-bit integer) and h (a signed 64-bit integer), and returns a signed 64-bit integer.` | a function spec |
| `a number is even rather than odd if it mod 2 is 0.` | an adjective |

## Example

```sigma run title="Declarations written in English"
use[std::io];

@decl {
    Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).
    LIMIT is a constant: a signed 64-bit integer equal to 3, known at compile time.
    area is a function that takes w (a signed 64-bit integer) and h
         (a signed 64-bit integer), and returns a signed 64-bit integer.
}

func area[w: i64, h: i64] return[i64] {
    return w * h;
}

func main[] {
    expr p = Point[x = 1.5, y = 2.0];
    io::print[area[2, LIMIT], " ", p.x, "\n"];
}
```

```text expect=0
6 1.5
```

## Specs

A sentence about a function is a spec, not a body. It states the shape the
function must have. The function is written as usual:

```sigma compile
@decl "a pure function that takes x (a signed 64-bit integer), and returns a boolean"
pure func is_small[x: i64] return[bool] {
    return x < 3;
}
```

An adjective becomes a pure predicate function. The name gets an `is_`
prefix: `even` gives `is_even`. The condition after `if` is a precondition.

```sigma compile
@decl {
    a number is even rather than odd if it mod 2 is 0.
}

func main[] {
    if[is_even[2]] { return; };
}
```

## `sigc decl`

The same reader is available as a command. It reads a declaration or a type
and writes the other form.

    sigc decl explain 'type Bytes = own mut slice[u8]'
    sigc decl declare 'buf as mutable array of 16 bytes'
    sigc decl c 'char *argv[]'

| Verb | Reads | Writes |
|---|---|---|
| `explain` | Sigma | English |
| `declare` | English | Sigma, checked by parsing it again |
| `print` | Sigma | canonical Sigma |
| `query` | Sigma | kind, mutability, ownership, arity, effect, element type |
| `c` | a C declaration | Sigma |
| `to-c` | Sigma | the C declaration of the same shape |

## Rules

- A sentence is checked like the declaration it writes. An error points at
  the words that did not match.
- An unreadable sentence is P039. The message says where reading stopped.
  `x as pointr to bool` says "did you mean 'pointer'? (at 'pointr')".
- A function spec and the function disagreeing is S112. A spec with no
  function is S113.
- A spec does not create a body. The function must be defined.
- A store sentence writes every field's type. The field order is the order
  in the sentence.
- An adjective may use another adjective, a field, a call, or an index.
- English is not free text. The vocabulary is the set the reference uses,
  and `explain` and `declare` are inverses for every accepted sentence.
- `@decl` adds only the declarations its sentences write. It is not a macro
  and it leaves no reader in the program.

> **Lowering.** Each sentence becomes the declaration it describes during
> parsing and checking. An adjective becomes a pure function. The generated
> declarations lower like handwritten code.
