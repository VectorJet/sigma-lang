use[std::io];

@decl {
    // shapes
    Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).
    Bytes is another name for an owned mutable slice of bytes.
    LIMIT is a constant: a signed 64-bit integer equal to 3, known at compile time.
    area is a function that takes w (a signed 64-bit integer) and h (a signed 64-bit integer), and returns a signed 64-bit integer.
}

func area[w: i64, h: i64] return[i64] {
    return w * h;
}

@decl "a pure function that takes x (a signed 64-bit integer), and returns a boolean"
pure func is_small[x: i64] return[bool] {
    return x < LIMIT;
}

func main[] {
    expr p = Point[x = 1.5, y = 2.0];
    io::println[[area[2, LIMIT]]];
    io::println[[is_small[2]]];
    io::println[[p.x]];
}
