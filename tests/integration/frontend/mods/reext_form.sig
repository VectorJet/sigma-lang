// A syntax form and its generator for reext_facade.sig (book 22.17).
export syntax stmt thrice count: expr body: block => thrice_impl;
export @comptime func thrice_impl[count: expr, body: code] return[expr] {
    return @ast {
        mut i: i64 = 0;
        limit[i < count][i += 1] {
            body;
        };
    };
}
