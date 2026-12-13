// An English precondition is a pre[...]: a call that breaks it is S081.
@decl {
    a number is even if it mod 2 is 0.
}

@decl "n is even and n is at least 2"
func half[n: i64] return[i64] {
    return n / 2;
}

func main[] {
    half[3];
}
