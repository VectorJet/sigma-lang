// Generators and a syntax form exported for meta_cross.sig (book 22.17).
export @comptime func twice[x: expr] return[expr] {
    return @ast { x + x };
}
export @comptime func getter[T][f: str] return[expr] {
    return @ast {
        func get_(f)[self: T] return[i64] { return self.(f); }
    };
}
export syntax stmt repeat count: expr body: block => repeat_impl;
export @comptime func repeat_impl[count: expr, body: code] return[expr] {
    return @ast {
        mut i: i64 = 0;
        limit[i < count][i += 1] {
            body;
        };
    };
}
