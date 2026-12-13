// Interface values (book 17.13): an interface is a type; a ptr[S] to a
// store[Iface] S converts to it, and op calls dispatch through S's op table
// (in the interface's op order, whatever order S declares them in).
// expect-out: 91 152 21 1
use[std::io];
interface sink {
    op put[self: sink, n: i64] return[i64];
    op name[self: sink] return[i64];
}
store[sink] counter {
    mut seen: i64;
    op put[self: counter, n: i64] return[i64] {
        return self.seen + n;
    }
    op name[self: counter] return[i64] {
        return 1;
    }
}
store[sink] doubler {
    k: i64;
    op name[self: doubler] return[i64] {
        return 2;
    }
    op put[self: doubler, n: i64] return[i64] {
        return n * self.k;
    }
}
func feed[s: noescape sink, n: i64] return[i64] {
    return s.put[n] * 10 + s.name[];
}
func main[] {
    mut c = counter[seen = 4];
    mut d = doubler[k = 3];
    mut s: sink = addr[d];
    expr first = s.put[7];
    set s = addr[c];
    io::print[feed[addr[c], 5], " ", feed[addr[d], 5], " ", first, " ", s.name[], "\n"];
}
