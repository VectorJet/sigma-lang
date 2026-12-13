// An own result is a fresh allocation, not a borrow: a callee with one
// pointer parameter whose result is own does not root the result at its
// argument (book 5.9.1), so the caller may return it even when the
// argument was the address of a local.
// expect-exit: 3
use[std::alloc::heap];
use[std::collections::text];

func fresh[p: noescape ptr[i64]] return[own str!heap::AllocError] {
    return text::concat["ab", "c"];
}

func label[] return[str] {
    mut x: i64 = 1;
    match fresh[addr[x]] {
        Ok[s] => { return s; },
        Err[e] => { return ""; },
    };
    return "";
}

func main[] return[i64] {
    return label[].len as i64;
}
