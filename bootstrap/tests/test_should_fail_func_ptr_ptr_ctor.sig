// ptr is an opaque pointer type, never a type constructor — ptr[func[..]] must
// be rejected with a clear message pointing at func[args...] return[type].
// expect-error: 1 takes no type argument

use[std.io];

declare func[add(a[int], b[int])] return[int] {
    return a + b;
};

declare func[main()] {
    expr[ptr[func[int] return[int]]][x] = addr[add];
};
