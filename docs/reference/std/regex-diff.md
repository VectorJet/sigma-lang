# Regular expressions and diffs

`std::text::regex` searches text for a pattern. `std::text::diff` computes the line
differences between two texts.

## `std::text::regex`

```sigma run title="Iteration over matches"
use[std::io];
use[std::text::regex];

func main[] return[i64!_] {
    mut re = regex::compile["(\\w+)=(\\d+)", 0]?;
    defer re.deinit[];
    mut m = regex::captures_new[];
    defer m.deinit[];

    expr s = "width=80, height=24";
    mut at = 0;
    limit[re.search[s, at, m]] {
        io::print[re.group[s, m, 1], " is ", re.group[s, m, 2], "\n"];
        set at = m.next[];
    };
    return Ok[0];
}
```

```text expect=0
width is 80
height is 24
```

- `compile[pattern, flags]` returns an error for a malformed pattern. A compiled pattern may be
  used for any number of searches.
- `search[text, from, m]` finds the first match at or after `from`. `full` requires a match of
  the complete text.
- `group[text, m, n]` is the text of group `n`; group 0 is the complete match. `m.start[n]` and
  `m.end[n]` are its positions, or -1 if the group did not participate.
- `m.next[]` is the position at which the next search begins.
- A backslash in a pattern is written `\\` in a string literal.

| Pattern | Matches |
|---|---|
| `.` `[a-z]` `[^a-z]` | any character except a newline; a character in the set; a character outside it |
| `\w` `\d` `\s` and `\W` `\D` `\S` | word characters, digits, whitespace, and their complements |
| `^` `$` `\b` | start, end, word boundary |
| `x*` `x+` `x?` `x{2,5}` | repetition; a following `?` selects the shortest match |
| `(x)` `(?:x)` `a\|b` | capturing group, non-capturing group, alternation |

With `regex::MULTILINE`, `^` and `$` match at each line. With `regex::DOTALL`, `.` matches a
newline. Back references and look-around assertions are not supported. The search time is linear
in the length of the text.

A `regex` caches state during a search and must not be shared between threads.

## `std::text::diff`

```sigma run title="A unified diff"
use[std::io];
use[std::text::diff];
use[std::collections::text];

func main[] return[i64!_] {
    expr old = "one\ntwo\nthree\n";
    expr new = "one\n2\nthree\n";
    mut d = diff::lines[old, new]?;
    defer d.deinit[];
    expr patch = d.unified[old, new, "old.txt", "new.txt", 1]?;
    io::print[patch[..]];
    text::free[patch];
    return Ok[0];
}
```

```text expect=0
--- old.txt
+++ new.txt
@@ -1,3 +1,3 @@
 one
-two
+2
 three
```

The last argument of `unified` is the number of context lines. `d.count[]` and `d.get[i]` give
access to the individual runs of equal, deleted, and inserted lines. `d.is_identical[]` tests
whether the texts are equal.
