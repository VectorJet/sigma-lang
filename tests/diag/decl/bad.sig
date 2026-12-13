// Each sentence below is wrong in one way (book 23.22).
@decl {
    Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit flaot).
    area is a function that takes w (a signed 64-bit integer), and returns a signed 64-bit integer.
    missing is a function that takes nothing, and returns nothing.
    V is a frobnicated thing.
    a number is even if it mod 2 iz 0.
}

func area[w: i64, h: i64] return[i64] {
    return w * h;
}

@decl "a pure function that takes x (a signed 64-bit integer), and returns a boolean"
func is_small[x: i64] return[bool] {
    return x < 3;
}

func main[] {
}
