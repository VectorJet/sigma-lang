// Test: `use[std.x as y]` aliases — every dispatch path must resolve the
// alias to the real store name, and the real name must keep working after
// aliasing. Covers: io builtin inline path (iop.out[str]), io dispatch op
// (iop.readln / iop.out[int] -> io_print), eval ns via alias (mem.init),
// expression op call via alias (mem.alloc).
// stdin: hello alias\n
// expect-out-raw: alias builtin ok\nreal name ok\nhello alias\n5\nmem alloc ok\n

use[std.io as iop];
use[std.malloc as mem];

declare func[main()] return[void] {
    // 1. io builtin inline path via alias
    op iop.out[str]["alias builtin ok\n"];

    // 2. real name still works after aliasing
    op io.out[str]["real name ok\n"];

    // 3. io dispatch op (io.readln) via alias
    vec[byte][buf] size[64];
    expr[bp] = addr[buf];
    eval iop.readln[bp, 63];
    op iop.out[str][bp];
    op iop.out[str]["\n"];

    // 4. io dispatch op (io.print, deterministic int) via alias
    op iop.out[int][5];
    op iop.out[str]["\n"];

    // 5. eval ns via alias + expression op call via alias
    eval mem.init[65536];
    expr[p] = mem.alloc[16];
    if[p != 0] {
        op iop.out[str]["mem alloc ok\n"];
    };
}
