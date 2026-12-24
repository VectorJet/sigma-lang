# Worked examples

The following programs are complete and combine constructs that are described separately in
other pages.

## Binary search

```sigma run
use[std::io];

func find[xs: slice[i64], target: i64] return[i64] {
    mut lo: i64 = 0;
    mut hi: i64 = len[xs] as i64 - 1;
    limit[lo <= hi] {
        expr mid = (lo + hi) / 2;
        if[xs[mid] == target] {
            return mid;
        };
        if[xs[mid] < target] {
            set lo = mid + 1;
        } else {
            set hi = mid - 1;
        };
    };
    return 0 - 1;
}

func main[] {
    expr xs: array[i64, 6] = [1, 3, 5, 7, 9, 11];
    io::print[find[xs, 7], " ", find[xs, 4], "\n"];
}
```

```text expect=0
3 -1
```

The slice parameter borrows the array; nothing is copied. `(lo + hi) / 2` is
checked integer division. The function returns `-1` for absence, so the type
stays `i64`.

## Insertion sort

```sigma run
use[std::io];

func sort[xs: mut slice[i64]] {
    over[i = 1 until len[xs] as i64] {
        mut j = i;
        limit[j > 0 && xs[j] < xs[j - 1]] {
            expr t = xs[j];
            set xs[j] = xs[j - 1];
            set xs[j - 1] = t;
            set j -= 1;
        };
    };
}

func main[] {
    mut values: array[i64, 6] = [5, 2, 9, 1, 5, 6];
    sort[values[..]];
    over[i = 0 until len[values]] {
        io::out[values[i]];
        if[i + 1 < len[values]] {
            io::out[" "];
        };
    };
    io::out["\n"];
}
```

```text expect=0
1 2 5 5 6 9
```

`sort` takes a `mut slice`, so it writes the caller's array. The inner
`limit` has no step; the body moves `j`. `t` is the only
temporary of the exchange.

## Ring buffer

```sigma run
use[std::io];

store ring {
    mut buf: array[i64, 4];
    mut head: i64;
    mut count: i64;

    op push[self: ring, v: i64] {
        expr at = (self.head + self.count) % 4;
        set self.buf[at] = v;
        if[self.count < 4] {
            set self.count += 1;
        } else {
            set self.head = (self.head + 1) % 4;
        };
    }

    op get[self: ring, i: i64] return[i64] {
        return self.buf[(self.head + i) % 4];
    }
}

func main[] {
    mut r = ring[buf = [0, 0, 0, 0], head = 0, count = 0];
    over[i = 1 to 6] {
        r.push[i];
    };
    io::print[r.count, " ", r.get[0], " ", r.get[1], " ", r.get[2], " ", r.get[3], "\n"];
}
```

```text expect=0
4 3 4 5 6
```

The buffer holds four values; the sixth push overwrites the oldest. `%` on a
positive index wraps it to the start of the buffer. An op with `self: ring` refers
to the receiver, so an assignment to a `mut` field changes the caller's value; see
[Stores](stores.md).

## Generic bounds

```sigma run
use[std::io];

store pt {
    x: i64;
    y: i64;
}

func larger[T: num][a: T, b: T] return[T] {
    if[a > b] {
        return a;
    };
    return b;
}

func mid[T: container][xs: T] return[i64] {
    return xs[1];
}

func get_x[T: aggregate][p: T] return[i64] {
    return p.x;
}

func main[] {
    expr xs: array[i64, 3] = [10, 30, 50];
    io::print[
        larger[5, 2],
        " ",
        mid[xs],
        " ",
        get_x[pt[x = 7, y = 8]],
        "\n",
    ];
}
```

```text expect=0
5 30 7
```

`num` permits arithmetic and ordering, `container` permits indexing, and
`aggregate` permits field access. Each bound is checked at the call, and the
callee is instantiated for the argument types.

## A state machine

```sigma run
use[std::io];

store[enum] State {
    Idle;
    Running;
    Done;
}

func next[s: State] return[State] {
    return match s {
        Idle => Running,
        Running => Done,
        Done => Idle,
    };
}

func name[s: State] return[str] {
    return match s {
        Idle => "idle",
        Running => "running",
        Done => "done",
    };
}

func main[] {
    mut s = State.Idle;
    over[i = 0 until 4] {
        io::out[name[s]];
        if[i < 3] {
            io::out[" "];
        };
        set s = next[s];
    };
    io::out["\n"];
}
```

```text expect=0
idle running done idle
```

The enum has no payload, so its values compare and copy as an integer. The
two matches are exhaustive; no `_` arm is needed.

> **Lowering.** These programs use no runtime support beyond `io::out` and
> integer helpers. A slice is two words, an array is inline, and an enum is
> its backing integer. The bounds checks in indexing and the checked
> arithmetic are the only inserted instructions.
