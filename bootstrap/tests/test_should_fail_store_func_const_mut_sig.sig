// test_should_fail_store_func_const_mut_sig.sig — E011 on bad mut-const rebind
//
// A mut func-typed store const can be rebound with op set, but the new
// function's signature must still match the declared const type: rebinding cb
// (func[int, int] return[int]) to one (func[int] return[int]) is E011, the
// same check a mutable func field gets. This proves mut consts aren't
// untyped escape hatches — mutability lifts the E009 gate, not the type check.
// expect-error: 1 error[S011]

use[std.io];

store[reg] {
    mut const[func[int, int] return[int]][cb] = addr[add];
}

declare func[add(a, b)] return[int] {
    return a + b;
}

declare func[one(a)] return[int] {
    return a;
}

declare func[main()] return[void] {
    op set[reg[cb]] = addr[one];
}
