// return[T from a, b] (book 5.9.1): the result may borrow from any named
// parameter, and the caller sees it rooted at the tightest of their
// arguments. A function that forwards to it names its own parameters.
// expect-exit: 5
func longer[a: str, b: str] return[str from a, b] {
    if[a.len > b.len] {
        return a;
    };
    return b;
}

func forward[x: str, y: str] return[str from x, y] {
    return longer[x, y];
}

func main[] return[i64] {
    expr s = forward["abc", "hello"];
    expr t = longer[s, "ab"];
    return t.len as i64;
}
