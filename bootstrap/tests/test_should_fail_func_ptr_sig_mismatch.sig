// A typed expr bind (expr[func[..] return[..]][name]) must match the func
// signature of its addr[..] initializer (E017).
// expect-error: 1 error[S037]

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[triple(a[int])] return[int] {
    return a * 3;
};

declare func[main()] {
    expr[func[int, int] return[int]][fp] = addr[triple];
};
