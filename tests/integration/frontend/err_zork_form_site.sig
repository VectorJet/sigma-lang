// A @zork raise in a syntax form's generator reports at the form that ran
// it (line 15), not at the generator, and a type capture is a type value
// that `t != num` tests (book 22.17, 23.21).
// expect-error: QTY001
// expect-diag: err_zork_form_site.sig:15:1
@zork domain["QTY", "Quantity"];
@zork code["QTY001", error, "A quantity wraps a number", "1.1"];
syntax item quantity name: ident ":" t: type => quantity_impl;
@comptime func quantity_impl[name: code, t: type] return[expr] {
    if[t != num] {
        @zork[error, "QTY001", "This quantity's type is not a num"];
    };
    return @ast { };
}
quantity label: str;
func main[] {
}
