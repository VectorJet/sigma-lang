// Refinement types (book 2.3.3): predicates, built-in refinements, the
// adjective form; constants are proven at compile time, dynamic values
// get a runtime assertion, refined params/returns become contracts.
// expect-out: 7 12 2 1 5 hi 3
use[std::io];
predicate Positive[x: i64] = x > 0;
pred even[n: i64] = n % 2 == 0;
func half[n: even[i64]] return[i64] {
    return n / 2;
}
func next_odd[n: i64] return[Positive[i64]] {
    return n * 2 + 1;
}
func count[n: nonnegative[i64]] return[i64] {
    expr m: nonnegative[i64] = n;
    return m + 1;
}
func main[] {
    const p: prime[i64] = 7;
    io::print[p, " "];
    mut e: even[i64] = 4;
    set e = 12;
    io::print[e, " "];
    expr q: prime i64 = 2;
    io::print[half[e] - q - q, " ", count[0], " ", next_odd[2], " "];
    expr s: ascii[str] = "hi";
    io::print[s, " "];
    expr ne: nonempty[str] = s;
    io::print[ne.len + 1, "\n"];
}
