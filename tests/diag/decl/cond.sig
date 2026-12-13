// Conditions with fields, calls, indexing and the result (book 23.22.2).
use[std::io];
store Box { w: i64; h: i64; }
@decl {
    a number is even if it mod 2 is 0.
    a Box is square if its w is its h.
}
pure func area[b: Box] return[i64] { return b.w * b.h; }

@decl "the length of s is at least 1 and the first item of s is positive"
@decl "the result is at least the last item of s"
func biggest[s: slice[i64]] return[i64] {
    mut m: i64 = s[0];
    over[i = 0 until s.len] {
        if[s[i] > m] { set m = s[i]; };
    };
    return m;
}

@decl "b's w is positive and the area of b is at most 100 and item 0 of xs is even"
func fit[b: Box, xs: slice[i64]] return[bool] { return is_square[b]; }

func main[] {
    io::println[[biggest[[3, 9, 40]], fit[Box[w = 3, h = 3], [2]]]];
}
