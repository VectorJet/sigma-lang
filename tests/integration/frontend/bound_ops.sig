// A type parameter's bound unlocks operations (book 16.2.2): num for
// arithmetic and ordering, container for indexing, aggregate for fields,
// callable for calls; any parameter may be assigned and compared for
// identity.
// expect-out: 5 true | 30 | 7 | 12 | true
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
func run[F: callable][f: F, v: i64] return[i64] {
    return f[v];
}
func same[T][a: T, b: T] return[bool] {
    expr c = a;
    return c == b;
}
func triple[x: i64] return[i64] {
    return x * 3;
}
func main[] {
    io::print[larger[5, 2], " ", larger[1.5, 0.5] > 1.0, " | "];
    expr xs: array[i64, 3] = [10, 30, 50];
    io::print[mid[xs], " | ", get_x[pt[x = 7, y = 8]], " | "];
    expr f: func[i64] return[i64] = triple;
    io::print[run[f, 4], " | ", same[3, 3], "\n"];
}
