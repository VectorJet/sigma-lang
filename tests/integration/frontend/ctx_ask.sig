// @ctx[] fields answered by parts of the toolchain that have not run yet:
// the backend (sigil --ctx-query), the C compiler (sigcc --ctx-query) and
// the codegen (the symbol of the function being checked).
// expect-out: true true true true main
use[std::io];
func main[] {
    io::print[@ctx[].gprs > 0, " ",
              @ctx[].c_ptr_bytes == @ctx[].ptr_bytes, " ",
              @ctx[].c_int_bytes == 4, " ",
              @ctx[].c_long_bytes >= @ctx[].c_int_bytes, " ",
              @ctx[].symbol, "\n"];
}
