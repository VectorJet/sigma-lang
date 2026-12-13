use[std::io];

@decl {
    a number is even rather than odd if it mod 2 is 0.
    a number is small if it is between 0 and 9.
    a Point is near if its x is less than 1 and its y is less than 1.
    Point is a store with 2 fields, x (a 64-bit float) and y (a 64-bit float).
}

@decl "n is even and n is not small"
func half[n: i64] return[i64] {
    return n / 2;
}

func main[] {
    io::println[[is_even[4], is_odd[4], is_small[12], is_near[Point[x = 0.5, y = 0.2]]]];
    io::println[[half[12]]];
}
