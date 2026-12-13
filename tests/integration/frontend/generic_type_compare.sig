// In an ordinary generic instance `T == f64`, `T != i64` and `T == num`
// fold like `typeof x == num` (book 1.4, 13.13): the branch not taken is
// dropped unchecked, so it may use ops the instance's T lacks.
// expect-out: f64 int other | 1 0 | 3 7
use[std::io];
func kind[T][x: T] return[str] {
    if[T == f64] {
        return "f64";
    } elif[T == int] {
        return "int";
    };
    return "other";
}
func isnum[T][x: T] return[i64] {
    if[!(T != num)] {
        return 1;
    };
    return 0;
}
func len_or[T][x: T] return[i64] {
    if[T == str] {
        return x.len as i64;
    } else {
        return x;
    };
}
func main[] {
    io::print[kind[1.5], " ", kind[3], " ", kind["s"], " | "];
    io::print[isnum[2], " ", isnum["a"], " | "];
    io::print[len_or["abc"], " ", len_or[7], "\n"];
}
