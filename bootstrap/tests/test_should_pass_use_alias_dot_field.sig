// Test: `use[std.x as y]` alias on the unified dot access form.
// mem.heap_start resolves to the REAL malloc store's public field address,
// so qword[mem.heap_start] reads / op set[qword[mem.heap_start]] writes
// exactly like malloc.heap_start. Deterministic: after init(4096) the
// heap_end - heap_start diff equals the init size, and the write/read
// round-trip returns the written value.
// expect-out-raw: 4096 777\n

use[std.malloc as mem];
use[std.io];

declare func[main()] return[void] {
    eval mem.init[4096];

    // dot read through the alias (address of the real store's field)
    expr[hs] = qword[mem.heap_start];
    expr[he] = qword[mem.heap_end];
    expr[diff] = he - hs;
    op io.out[int][diff];
    op io.out[str][" "];

    // dot write through the alias, then read it back
    op set[qword[mem.heap_start]] = 777;
    expr[back] = qword[mem.heap_start];
    op io.out[int][back];
    op io.out[str]["\n"];
}
