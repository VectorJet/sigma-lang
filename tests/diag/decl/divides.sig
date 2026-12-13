// A predicate phrase as a precondition: "3 divides n" is pre[divides[3, n]].
@zork frame["{a} divides {b}"]
pure func divides[a: i64, b: i64] return[bool] {
    return b % a == 0;
}

@decl "3 divides n"
func third[n: i64] return[i64] {
    return n / 3;
}

func main[] {
    third[7];
}
