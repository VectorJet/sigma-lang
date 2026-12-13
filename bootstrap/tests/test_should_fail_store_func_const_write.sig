// test_should_fail_store_func_const_write.sig — E009 on store-const writes
//
// Consts declared in store bodies are immutable: op set[reg[cb]] = addr[sub]
// must be rejected even though the type would be compatible. The same holds
// for plain (non-func) store consts: op set[reg[c]] = 6 is E009 too.
// expect-error: 1 error[S009]

use[std.io];

store[reg] {
    const[func[int, int] return[int]][cb] = addr[add];
    const[int][c] = 5;
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[sub(a, b)] return[int] {
    return a - b;
}

declare func[main()] return[void] {
    op set[reg[cb]] = addr[sub];
    op set[reg[c]] = 6;
}
