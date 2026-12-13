// mpriv.sig — module member privacy fixture.
//
// `private` decls are visible only inside their own module (plain-name
// references from sibling funcs/consts). Qualified access from an
// importing file (mpriv.SECRET / mpriv.hidden[...]) is rejected with
// error[E036]: module member is not public.
const[int][PUB] = 314;

// Module-internal plain-name references to the private members below.
declare func[shown(x)] return[int] {
    expr[y] = hidden[x];      // private func call (plain name)
    return y + SECRET;        // private const read (plain name)
}

private declare func[hidden(x)] return[int] {
    return x * 2;
}

private const[int][SECRET] = 99;
