// The own exception covers own results only: a plain borrow of the single
// pointer parameter is still rooted at its argument, so returning it from
// a function that passed the address of a local is S012 (book 5.9.1).
// expect-error: S012
func same[p: noescape ptr[i64]] return[ptr[i64]] {
    return p;
}

func leak[] return[ptr[i64]] {
    mut x: i64 = 1;
    return same[addr[x]];
}

func main[] {
    expr q = leak[];
}
