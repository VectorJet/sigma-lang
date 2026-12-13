// any (book 1.9, 3.3.10, 5.3): every value can be viewed as any, a
// { type_id, addr } pair pointing at the value; as T checks the id.
// expect-out: 42 hi 7 2.5 1
use[std::io];
store pt {
    x: i64;
    y: i64;
}
func show[v: any] {
    io::print["?"];
}
func as_int[v: any] return[i64] {
    return v as i64;
}
func main[] {
    mut n: i64 = 42;
    expr a: any = n;
    io::print[a as i64, " "];
    expr s: any = "hi";
    io::print[s as str, " "];
    expr p = pt[x=3, y=4];
    expr ap: any = p;
    expr q = ap as pt;
    io::print[q.x + q.y, " "];
    expr f: any = 2.5;
    io::print[f as f64, " "];
    set n = 1;
    io::print[as_int[n], "\n"];
}
