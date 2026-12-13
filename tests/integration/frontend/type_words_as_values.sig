// Type words name values outside type positions (book Appendix B.3): only
// func, union, closure, void and null are reserved. A value of the same
// name does not change what the word means as a type.
// expect-exit: 0
use[vector_new from std::collections::vector];
use[std::alloc::heap];

store Token {
    raw: str;
    word: i64;
    range: i64;
}

func size[array: i64] return[i64] {
    return array * 2;
}

func main[] return[i64] {
    expr raw = "abc";
    expr word: i64 = 5;
    expr str: i64 = 3;                       // a value called str ...
    expr s: str = "xy";                      // ... and str the type
    mut ptr = vector_new[str][heap::default_allocator[]];
    ptr.push[s];
    expr t = Token[raw = raw, word = word, range = str];
    expr slice: array[i64, 2] = [size[t.word], t.range];
    expr i64v = str as i64 + 0;
    mut bad: i64 = 0;
    if[slice[0] != 10 || slice[1] != 3] { set bad += 1; };
    if[ptr.get[0].len != 2 || t.raw.len != 3] { set bad += 2; };
    if[i64v != 3] { set bad += 4; };
    return bad;
}
