// Copying a function pointer through a plain (untyped) expr bind keeps the
// indirect-call semantics: `expr[g] = fp;` must still emit an indirect
// call when invoked as g[...], not a direct call to a non-existent label.
// expect-out-raw: 42\n

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[main()] {
    mut expr[func[int, int] return[int]][fp] = addr[add];
    expr[g] = fp;                 // untyped copy of the function pointer
    expr[r] = g[11, 31];
    op io.out[int][r];
    op io.out[str]["\n"];
};
