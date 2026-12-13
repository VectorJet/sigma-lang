// stdlib composability: pure use[...] resolution with no special treatment.
//
//   main ──use[std.string]──▶ std/string.sig ──use[vec]──▶ std/vec.sig
//   main ──use[std.io]──────▶ std/io.sig ──────use[sys]──▶ std/sys.sig
//   main ──use[std.sys]─────▶ (direct submodule use)
//
// std/vec.sig is named `vec`, which is also the language's vector keyword —
// module names are words, so keywords are valid names.
// expect-out-raw: 7\n3\n16\n

use[std.io];
use[std.string];
use[std.sys];

declare func[main]() return[void] {
    // string.slen delegates to vec.strlen (main -> std.string -> std.vec)
    eval string.slen["compose"];
    expr[n] = string[len];
    op io.out[int][n];
    op io.out[str]["\n"];

    // direct use of the vec submodule (keyword-named module)
    eval vec.strlen["abc"];
    expr[v] = vec[result];
    op io.out[int][v];
    op io.out[str]["\n"];

    // direct use of the sys submodule: open + fstat + close
    expr[fd] = sys.sys_open["test_data.txt", 0, 0];
    vec[byte][sbuf] size[144];
    expr[sbuf_ptr] = addr[sbuf];
    eval sys.sys_fstat[fd, sbuf_ptr];
    expr[sz] = qword[sbuf_ptr + 48];
    op io.out[int][sz];
    op io.out[str]["\n"];
    eval sys.sys_close[fd];
}
