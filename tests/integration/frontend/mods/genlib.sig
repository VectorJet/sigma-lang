// Generators a test imports: meta_compose.sig and err_iface_line.sig.
// The comment and blank lines here matter: diagnostics must still name
// the source's own lines.
use[std::io];

@comptime func word[t: type] return[expr] {
    expr n = t.name;
    return @ast { io::print[n, " "]; };
}

// words for every compound field's element, from type values in locals
export @comptime func Elems[T] return[expr] {
    expr fs    = @fields[T];
    mut out    = @ast {};
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr ft = fs[i].type;
        expr k  = ft.kind;
        if[k == "array" || k == "union"] {
            expr et  = ft.elem;
            set out  = out ++ word[et];
        };
    };
    return @ast { func elems[] { out; } };
}

export @comptime func Show[T] return[expr] {
    return @ast { func show[obj: T] return[i64] { return obj.age; } };
}

export @comptime func Bad[T] return[expr] {

    // blank and comment lines before the mistake
    return @ast { func bad[obj: T] return[i64] { return obj.nothere; } };
}

export @comptime func Years[T] return[expr] {
    return @ast { func years[obj: T] return[i64] { return obj.age; } };
}
