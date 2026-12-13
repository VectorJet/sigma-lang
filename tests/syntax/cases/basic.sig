func add[a: i64, b: i64] return[i64] {
    mut x = a + b * 2;
    set x += 1;
    if[x > 10 && a == a] {
        return x;
    };
    return 0;
}

func main[] return[i64] {
    return add[1, 2];
}
