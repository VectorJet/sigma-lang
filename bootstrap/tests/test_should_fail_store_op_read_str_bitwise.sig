// Negative test: expr[x] = lst[i] reads resolve store vec element types, so a
// bitwise op on a vec[str] element read (& with int) must fail with E004.
// expect-error: 1 error[S004]

use[std.io];

store[bag] {
    vec[str][names] size[4];

    declare op[bad()] {
        expr[x] = names[0] & 1;
    };
}

declare func[main] {
    halt;
}
