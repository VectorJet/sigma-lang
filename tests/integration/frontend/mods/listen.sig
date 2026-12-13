// Listeners exported for meta_listen.sig (book 22.16): they see the events
// of every module that uses this one. secret is not exported, so it does
// not.
export @comptime func tag[s: code] return[expr] {
    expr d  = @syntax[s];
    expr nm = d.name;
    return @ast {
        func tag_(nm)[] return[str] { return nm; }
    };
}
export @comptime on[store] tag;
export @comptime func count_decls[] return[expr] {
    expr ds = @decls[];
    expr n  = ds.len;
    return @ast {
        func decl_count[] return[i64] { return n; }
    };
}
export @comptime on[done] count_decls;
@comptime func secret[s: code] return[expr] {
    expr d  = @syntax[s];
    expr nm = d.name;
    return @ast {
        func secret_(nm)[] return[i64] { return 1; }
    };
}
@comptime on[store] secret;
