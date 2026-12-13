// Compile-time lists (book 22.15.7): @list[T] grows with ++ in a loop and
// is read back by index and len; here a store's i64 fields filtered by type
// into an enum, and words deduplicated into another.
// expect-out: 3 2 2
use[std::io];
store rec {
    a: i64;
    label: str;
    b: i64;
    ratio: f64;
    c: i64;
}
// the i64 fields only: collected into a list in a loop
@comptime func int_fields[T] return[expr] {
    expr fs = @fields[T];
    mut names = @list[str];
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        if[fs[i].type.name == "i64"] {
            set names = names ++ [fs[i].name];
        };
    };
    expr n = names.len;
    return @make_enum["intfield", names] ++ @ast {
        func int_field_count[] return[i64] { return n; }
    };
}
// unique words: a list read back while it grows
@comptime func uniq[] return[expr] {
    expr words = ["red", "green", "red", "blue", "green"];
    mut seen = @list[str];
    mut i: i64 = 0;
    limit[i < words.len][i += 1] {
        mut dup: bool = false;
        mut j: i64 = 0;
        limit[j < seen.len][j += 1] {
            if[seen[j] == words[i]] {
                set dup = true;
            };
        };
        if[!dup] {
            set seen = seen ++ [words[i]];
        };
    };
    return @make_enum["colour", seen];
}
@comptime {
    int_fields[rec];
};
@comptime {
    uniq[];
};
func main[] {
    io::print[int_field_count[], " ", intfield.c.tag, " ", colour.blue.tag, "\n"];
}
