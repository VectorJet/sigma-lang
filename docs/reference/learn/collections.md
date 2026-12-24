# Collections

The standard library provides containers whose size changes at run time. A container
receives an allocator at construction and is released with `deinit[]`.

## Vectors

```sigma run title="A vector"
use[std::io];
use[std::alloc::heap];
use[vector_new from std::collections::vector];

func main[] return[i64!_] {
    mut xs = vector_new[i64][heap::default_allocator[]];
    defer xs.deinit[];

    over[i = 1 to 5] { xs.push[i * 10]?; };
    xs.put[0, 99];
    expr last = xs.pop[];

    over[i = 0 until xs.count[]] { io::print[xs.get[i], " "]; };
    io::print["(popped ", last, ")\n"];
    return Ok[0];
}
```

```text expect=0
99 20 30 40 (popped 50)
```

`use[vector_new from std::collections::vector]` imports a single name, which is then used
without a module prefix. The deferred `deinit[]` executes on every exit of the function,
including the propagation of an error by `push`.

The element type is a type argument: `vector_new[Book]` constructs a vector of `Book`.

## Hash maps

A hash map associates keys with values:

```sigma run title="A map from text to number"
use[std::io];
use[std::alloc::heap];
use[hashmap_str from std::collections::hashmap];

func main[] return[i64!_] {
    mut stock = hashmap_str[i64][heap::default_allocator[]];
    defer stock.deinit[];

    stock.put["apples", 3]?;
    stock.put["pears", 5]?;
    stock.put["apples", stock.get_or["apples", 0] + 4]?;

    io::print[stock.count[], " kinds, ", stock.get_or["apples", 0], " apples, "];
    io::print[stock.get_or["plums", 0], " plums\n"];
    return Ok[0];
}
```

```text expect=0
2 kinds, 7 apples, 0 plums
```

`get_or[key, default]` returns `default` for an absent key. `contains[key]` tests for
presence.

A `str` key is stored as a view, and its text must remain valid for the lifetime of the
map.

## Iteration

```sigma run title="Iterating over a sorted tree"
use[std::io];
use[std::alloc::heap];
use[tree_str from std::collections::tree];
use[hashmap_i64 from std::collections::hashmap];

func main[] return[i64!_] {
    expr a = heap::default_allocator[];

    mut m = hashmap_i64[i64][a];
    defer m.deinit[];
    m.put[1, 10]?;
    m.put[2, 20]?;
    mut sum = 0;
    mut it = m.iter[];
    limit[it.next[]] { set sum += it.key[] * it.value[]; };
    io::print[sum, "\n"];

    mut t = tree_str[i64][a];
    defer t.deinit[];
    t.put["pear", 2]?;
    t.put["apple", 1]?;
    t.put["plum", 3]?;
    mut key = t.min_key[] catch[""];
    limit[key.len > 0] {
        io::print[key, "=", t.get_or[key, 0], " "];
        set key = t.next_key[key] catch[""];
    };
    io::print["\n"];
    return Ok[0];
}
```

```text expect=0
50
apple=1 pear=2 plum=3 
```

The iteration order of a hash map is not specified. A tree iterates in key order.

## Selection

| Requirement | Container |
|---|---|
| growable sequence | `vector` |
| values by key | `hashmap` |
| membership | `hashset` |
| values in key order | `tree` |
| first in, first out | `queue` |
| last in, first out | `stack` or `vector` |
| incremental construction of text | `text::builder` |

[Collections](../std/collections.md) describes each of them.

## Exercises

1. Copy the distinct elements of an array into a `vector`, using a `hashset_i64`.
2. Count the occurrences of each letter in a text.

Next: [Generics, closures, and interfaces](generics.md)
