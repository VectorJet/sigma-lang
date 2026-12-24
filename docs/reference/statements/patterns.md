# Patterns

`match` selects one arm by a pattern. A pattern can be a constant, a range,
a list of alternatives, a type, a tuple, or a binding. The match must cover
every value of the scrutinee's type.

Detailed description: [`match`](../concepts/match.md).

## Syntax

```text
match   := "match" expr "{" arm { "," arm } "," "}"
arm     := pattern "=>" expr
pattern := "_" | literal | "(" pattern { "," pattern } ")"
         | pattern ".." pattern | pattern "|" pattern
         | name [ "[" name { "," name } "]" ] | type
```

## Rules

- `_` matches any value and binds nothing. An arm with `_` makes the match
  exhaustive.
- A constant pattern compares by value. Strings, chars, integers, and
  booleans are allowed.
- `a..b` is an inclusive range. It works on integers and chars.
- `p1 | p2` lists alternatives in one arm. It is not a bitwise OR.
- A bare name binds the value. A name with brackets binds a payload:
  `Node[a, b]`.
- A type pattern matches the active union member: `i64`, `str[s]`. The match
  on a union must cover every member or use `_`.
- A tuple pattern matches slot by slot and may nest: `(0, (x, 4))`.
- The scrutinee is evaluated once. Patterns are checked in order; the first
  match wins.
- A block arm `{ ... }` is a statement, not a value (S006). Use a `return`
  inside the arm or bind with `expr`.

## Example

```sigma run title="Literal, range and or patterns"
use[std::io];

func name[n: i64] return[str] {
    return match n {
        0 => "zero",
        1..3 => "small",
        4 | 5 => "four or five",
        _ => "other",
    };
}

func main[] {
    io::print[name[0], " ", name[2], " ", name[5], " ", name[9], "\n"];
}
```

```text expect=0
zero small four or five other
```

Strings and tuples are patterns too:

```sigma run title="String and tuple patterns"
use[std::io];

func word[s: str] return[str] {
    return match s {
        "one" => "1",
        "two" => "2",
        _ => "?",
    };
}

func pair[p: tuple[i64, i64]] return[i64] {
    return match p {
        (0, _) => 0,
        (a, b) => a * 10 + b,
    };
}

func main[] {
    io::print[word["two"], " ", pair[(4, 2)], "\n"];
}
```

```text expect=0
2 42
```

> **Lowering.** A dense integer match becomes a sigIL `switch`, a jump table.
> A sparse match becomes a chain of compares. A union match reads the tag and
> branches; a payload binding loads the field. A string match compares bytes.
