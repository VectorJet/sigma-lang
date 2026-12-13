/*
 * std/nit/perf — the perf lints: low-level performance traps (warn).
 *
 * Each def[] is a lint's table entry: name, code, group, a one-line
 * description, and the card `sigc explain` prints (why, how to fix, a bad
 * and an idiomatic example). Its check is in check.sig's walk.
 */

use[def from std::nit::table];

export func perf_lints[] {
    def[
        "large-copy-in-loop",
        "N026",
        2,
        "A store or array of more than 64 bytes copied into a new binding inside a loop ('expr y = x;')",
        "Each iteration copies every byte of the value; calls pass stores by reference, but a binding copies.",
        "Read the fields you need, or keep one copy outside the loop.",
        "limit[i = 0][i < n][i += 1] {\n    expr s = scene;\n    draw[s, i];\n};",
        "limit[i = 0][i < n][i += 1] {\n    draw[scene, i];\n};",
    ];
    def[
        "alloc-in-loop",
        "N027",
        2,
        "A heap allocation that runs on every iteration of a loop",
        "Each iteration allocates again; one allocation outside the loop, reused, is cheaper.",
        "Allocate once before the loop and reuse the memory.",
        "limit[i = 0][i < n][i += 1] {\n    expr buf = heap::alloc_addr[256, 8];\n    work[buf];\n    heap::free_addr[buf, 256, 8];\n};",
        "expr buf = heap::alloc_addr[256, 8];\nlimit[i = 0][i < n][i += 1] {\n    work[buf];\n};\nheap::free_addr[buf, 256, 8];",
    ];
    def[
        "redundant-cast",
        "N028",
        2,
        "A value converted with 'as' to the type it already has",
        "The conversion copies the value into the same type and does nothing else.",
        "Drop the as.",
        "expr total: i64 = sum[];\nreturn total as i64;",
        "expr total: i64 = sum[];\nreturn total;",
    ];
}
