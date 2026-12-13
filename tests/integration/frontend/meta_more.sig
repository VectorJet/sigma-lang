// Comptime types (book 22.5.1): a type-valued const in a comptime block is
// a type, its width computed by compile-time execution; syntax transforms
// (22.7): a generator adds an attribute to a declaration through
// @syntax[...]; value splicing (22.4): (expr) in an @ast block.
// expect-out: 4001 12 6 16
use[std::io];
pure func compute_width[] return[i64] {
    return 12;
}
@comptime {
    const W = compute_width[];
    const MyInt = int[signed=0, width=W];
}
func triple[x: i64] return[i64] {
    return x * 3;
}
@comptime func make_pure[target: expr] return[expr] {
    expr fn = @syntax[target];
    fn.add_attribute[#[pure]];
    return fn;
}
@comptime {
    make_pure[triple];
}
// legal only because triple is now pure (S054 otherwise)
pure func use_it[x: i64] return[i64] {
    return triple[x];
}
@comptime func scaled[n: i64] return[expr] {
    return @ast { 4 * (n * 2) };
}
func main[] {
    expr x: MyInt = 4000;
    io::print[x + 1, " ", @widthOf[MyInt], " ", use_it[2], " ", scaled[2], "\n"];
}
