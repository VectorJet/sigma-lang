// Generics (book 16.2): explicit and inferred instantiation, bounds,
// generic stores with ops, one instance per type set.
// expect-out: 42 hi
// expect-out: 30 5.5
// expect-out: 7 8
// expect-out: x y
// expect-exit: 9
use[std::io];
func id[T][x: T] return[T] {
    return x;
}
func add[T: num][a: T, b: T] return[T] {
    return a + b;
}
func pick[T][c: bool, a: T, b: T] return[T] {
    if[c] { return a; };
    return b;
}
store box[T] {
    mut value: T;
    op get[self: box[T]] return[T] {
        return self.value;
    }
    op put[self: box[T], v: T] {
        set self.value = v;
    }
}
func main[] return[i64] {
    io::print[id[i64][42], " ", id["hi"], "\n", add[10, 20], " ", add[2.25, 3.25], "\n"];
    mut b = box[i64][value = 7];
    io::print[b.get[], " "];
    b.put[8];
    io::print[b.get[], "\n"];
    expr s = box[str][value = "x"];
    io::print[s.get[], " ", pick[false, 'x', 'y'], "\n"];
    expr small: u8 = 4;
    return add[i64][small as i64, 5];
}
