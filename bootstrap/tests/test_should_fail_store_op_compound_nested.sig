// Expected failure: a compound bitwise op on a store vec[str] field nested
// inside an if block within a store op body must fail with error[E004].
// Store op bodies are walked recursively, so op-sets inside nested
// if/match/limit blocks are checked too.
// expect-error: 1 error[S004]

use[std.io];

store[bag] {
    vec[str][lst] size[4];

    declare op[bad(x)] {
        if[x > 0] {
            op set[lst[0]] |= 1;
        };
    };
}

declare func[main] {
    halt;
}
