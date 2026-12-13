// A broken syntax declaration, imported by err_import_syntax.sig: its error
// is this file's, at this line (book 22.17).
export syntax stmt twice body: block = twice_impl;
export @comptime func twice_impl[body: code] return[expr] {
    return @ast {
        body;
        body;
    };
}
