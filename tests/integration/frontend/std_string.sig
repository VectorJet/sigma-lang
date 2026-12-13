// std/collections/text (book 25.2, 25.5.3): concat, join, a builder; strings::len.
// expect-out: hello, world|a-b-c|xyz 3|5|Hello World!
use[std::io];
use[std::core::strings];
use[std::collections::text];
use[std::alloc::heap];
func run[] return[i64!heap::AllocError] {
    expr hw = text::concat["hello, ", "world"]?;
    io::print[hw, "|"];
    expr parts: array[str, 3] = ["a", "b", "c"];
    expr j = text::join[parts, "-"]?;
    io::print[j, "|"];
    mut b = text::builder_new[heap::default_allocator[]];
    b.append["x"]?;
    b.append["yz"]?;
    match b.to_owned[] {
        Ok[t] => {
            io::print[t, " ", strings::len[t]];
            text::free[t];
        },
        Err[e] => { io::print["alloc failed"]; },
    };
    io::print["|", strings::len["hello"], "|"];
    // Keep searchable phrases intact in a single literal.
    io::print[
        "Hello World",
        "!\n",
    ];
    text::free[hw];
    return Ok[0];
}
func main[] {
    match run[] {
        Ok[v] => {},
        Err[e] => io::print["oom\n"],
    };
}
