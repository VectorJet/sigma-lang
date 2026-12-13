// term::styled_buffer: style output, growth and merging independent buffers.
// flags: --test
// args: -q
use[term::styled_buffer];
use[term::style];
use[term::color];

func test_styled_output_and_growth[] {
    mut b = styled_buffer::new[4];
    expr bp = addr[b];
    bp.styled[style::new[].red[].bold[], "alert", 3];
    bp.plain["!"];
    test::eq_str[bp.text[], "\x1b[1;31malert\x1b[0m!"];
    test::check[bp.capacity[] >= bp.length[], "buffer grew to fit output"];
    bp.deinit[];
}

func test_merge_worker_buffers[] {
    mut a = styled_buffer::new[0];
    mut b = styled_buffer::new[0];
    expr ap = addr[a];
    expr bp = addr[b];
    ap.plain["left"];
    bp.styled[style::new[].bright_green[], "right", 3];
    ap.merge[b];
    test::eq_str[ap.text[], "left\x1b[92mright\x1b[0m"];
    ap.deinit[];
    bp.deinit[];
}
