// @ctx[] asks the toolchain context from compile-time code: each field folds
// to a constant, in a const, in a comptime branch, and in what a generator
// injects (features/comptime/context).
// expect-out: true true the function 'main' false true generator 'tag' true
use[std::io];
const PTR = @ctx[].ptr_bytes;
const BITS: i64 = @comptime {
    mut b: i64 = 64;
    if[@ctx[].ptr_bytes == 4] {
        set b = 32;
    };
    return b;
};
@comptime func tag[] return[expr] {
    return @ast { @ctx[].injected_by };
}
@comptime func flag[] return[expr] {
    return @ast { @ctx[].injected };
}
func main[] {
    expr by: str = tag[];
    io::print[PTR == @typeInfo[rawptr].size, " ",
              @ctx[].is_32bit == (PTR == 4), " ",
              @ctx[].where, " ",
              @ctx[].injected, " ",
              flag[], " ",
              by[0..14], " ",
              BITS == PTR * 8, "\n"];
}
