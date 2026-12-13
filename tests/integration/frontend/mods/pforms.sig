// A procedural statement form exported for meta_proc.sig (book 22.17.1).
// when c1 { ... } else c2 { ... } ...: a chain of guarded blocks, parsed
// by its own function
export syntax stmt when => parse_when;
export @comptime func parse_when[p: parser] return[expr] {
    expr c = p.expr[];
    expr b = p.block[];
    mut out = @ast {
        if[c] {
            b;
        };
    };
    limit[p.at_word["else"]] {
        p.expect_word["else"];
        expr c2 = p.expr[];
        expr b2 = p.block[];
        set out = out ++ @ast {
            if[!(c) && c2] {
                b2;
            };
        };
    };
    return out;
}
