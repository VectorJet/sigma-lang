# A complete program

This chapter develops a program that reads a text and prints its most frequent words.

## Separation into words

A word is a sequence of letters. The following store iterates over the words of a text:

```text
store Words {
    text: str;
    mut at: i64 = 0;

    // The next word, or null at the end.
    op next[self: Words] return[?str] { ... }
}
```

`next` returns `null` at the end of the text.

## Counting

A `hashmap_str[i64]` holds the number of occurrences of each word. Its keys are views of
the text.

## Selection of the most frequent words

For each line of output, the program iterates over the map and selects the largest count.
Words with equal counts are ordered alphabetically, since the iteration order of a hash
map is not specified.

## The program

```sigma run title="The most common words"
use[std::io];
use[std::core::strings];
use[std::alloc::heap];
use[hashmap from std::collections::hashmap];
use[hashmap_str from std::collections::hashmap];

store Words {
    text: str;
    mut at: i64 = 0;

    op next[self: Words] return[?str] {
        limit[self.at < self.text.len as i64 && !is_letter[self.text[self.at]]] {
            set self.at += 1;
        };
        expr start = self.at;
        limit[self.at < self.text.len as i64 && is_letter[self.text[self.at]]] {
            set self.at += 1;
        };
        if[self.at == start] { return null; };
        return self.text[start until self.at];
    }
}

func is_letter[c: u8] return[bool] {
    return match c {
        b'a'..b'z' => true,
        b'A'..b'Z' => true,
        _ => false,
    };
}

// The key with the largest count, the alphabetically first among equals.
func most_common[counts: hashmap[str, i64]] return[str] {
    mut best = "";
    mut most = 0;
    mut it = counts.iter[];
    limit[it.next[]] {
        expr n = it.value[];
        if[n > most || n == most && strings::compare[it.key[], best] < 0] {
            set most = n;
            set best = it.key[];
        };
    };
    return best;
}

func report[text: str, lines: i64] return[i64!_] {
    mut counts = hashmap_str[i64][heap::default_allocator[]];
    defer counts.deinit[];

    mut words = Words[text = text];
    mut more = true;
    limit[more] {
        match words.next[] {
            null => { set more = false; },
            str[w] => { counts.put[w, counts.get_or[w, 0] + 1]?; },
        };
    };

    over[i = 0 until lines] {
        expr word = most_common[counts];
        if[word.len == 0] { break; };
        io::print[counts.get_or[word, 0], " ", word, "\n"];
        counts.put[word, 0]?;
    };
    return Ok[0];
}

func main[] return[i64!_] {
    expr text = "the cat and the dog and the bird saw a cat";
    report[text, 3]?;
    return Ok[0];
}
```

```text expect=0
3 the
2 and
2 cat
```

The count of a printed word is set to 0, which excludes it from later iterations.

## Reading a file

The following version of `main` reads the file named on the command line:

```text
use[std::process::args];
use[std::fs];

func main[] return[i64!_] {
    if[args::count[] < 2] {
        io::eprint[["usage: words FILE\n"]];
        return Ok[2];
    };
    expr text = fs::load[args::get[1]]?;
    report[text[..], 10]?;
    text::free[text];       // needs use[std::collections::text]
    return Ok[0];
}
```

If the file does not exist, `?` propagates the error, and the program reports it and exits
with status 1.

## Organization as a project

`Words` and `is_letter` can be moved to a module `words.sig` with `@test` blocks. A
`build.sig` is written as described in [Modules and projects](modules.md).

## Exercises

1. Treat `The` and `the` as the same word. `strings::to_lower` converts a byte.
2. Read the number of lines to print from the second argument.

## Further reading

- [Worked examples](examples.md) contains further complete programs.
- [The standard library](../std/overview.md) describes the available modules.
- The In depth section treats each major construct in a separate page.
- The language reference states the rules of each construct.
