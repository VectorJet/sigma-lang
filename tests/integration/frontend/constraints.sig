// User constraints (book 16.2.2): a named set of ops; stores satisfy it
// with matching ops, primitives through their operators; inside the
// generic a constraint op is called by name. Bounds compose with +.
// Interfaces (book 17.13): the impl's ops inherit the contracts.
// expect-out: 7 12 1 false 9 4
use[std::io];
constraint Addable[T] {
    op add[lhs: T, rhs: T] return[T];
}
constraint Ordered[T] {
    op lt[lhs: T, rhs: T] return[bool];
}
store money {
    cents: i64;
    op add[self: money, other: money] return[money] {
        return money[cents = self.cents + other.cents];
    }
}
func total[T: Addable][a: T, b: T] return[T] {
    return add[a, b];
}
func least[T: Addable + Ordered][a: T, b: T] return[T] {
    if[lt[a, b]] {
        return a;
    };
    return b;
}
interface sink {
    pre[n >= 0]
    op put[self: sink, n: i64] return[i64];
}
store[sink] counter {
    mut seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return self.seen + n;
    }
}
func main[] {
    io::print[total[3, 4], " "];
    expr m = total[money[cents = 5], money[cents = 7]];
    io::print[m.cents, " ", least[1, 2], " ", least[0.5, 3.0] > 1.0, " "];
    mut c = counter[seen = 4];
    io::print[c.put[5], " ", c.seen, "\n"];
}
