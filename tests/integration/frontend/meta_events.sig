// Compiler events (book 22.16): on[store] runs a generator for each store
// the module declares; on[done] runs one once every declaration is known,
// and @decls[] lets it see them all (here: a function listing every
// function, which main calls before it exists in the source).
// expect-out: point size
// expect-out: tag_point tag_size helper main end
use[std::io];
store point {
    x: i64;
    y: i64;
}
store size {
    w: i64;
    h: i64;
}
// every store of the module gets tag_<name>
@comptime func tag[s: code] return[expr] {
    expr d  = @syntax[s];
    expr nm = d.name;
    return @ast {
        func tag_(nm)[] return[str] { return nm; }
    };
}
@comptime on[store] tag;
// once the module is checked: one function listing every function
@comptime func registry[] return[expr] {
    expr ds = @decls[];
    mut body = @ast { };
    mut i: i64 = 0;
    limit[i < ds.len][i += 1] {
        if[ds[i].kind == "function"] {
            expr nm = ds[i].name;
            set body = body ++ @ast { io::print[nm, " "]; };
        };
    };
    return @ast {
        func list_all[] { body; io::print["end\n"]; }
    };
}
@comptime on[done] registry;
func helper[] return[i64] {
    return 1;
}
func main[] {
    io::print[tag_point[], " ", tag_size[], "\n"];
    list_all[];
}
