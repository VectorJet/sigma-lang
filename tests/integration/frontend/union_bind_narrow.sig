// A catch-all binding narrows to the one variant the earlier arms leave
// (book 12.5); with two left it stays the union; a nominal enum stays the enum.
// expect-exit: 18
store[enum] Shape {
    Circle[i64];
    Empty;
}
func radius[s: Shape] return[i64] {
    match s {
        Circle[r] => return r,
        Empty => return 0,
    };
}
func opt[f: bool] return[i64 | null] {
    if[f] { return 5; };
    return null;
}
func mixed[] return[i64 | str | null] {
    return "abc";
}
func main[] return[i64] {
    mut total: i64 = 0;
    match opt[true] {
        null => set total += 100,
        v => set total += v,
    };
    match opt[false] {
        null => set total += 1,
        v => set total += v,
    };
    match mixed[] {
        null => set total += 100,
        i64 => set total += 100,
        s => set total += s.len as i64,
    };
    expr sh: Shape = Circle[9];
    match sh {
        Empty => set total += 100,
        c => set total += radius[c],
    };
    return total;
}
