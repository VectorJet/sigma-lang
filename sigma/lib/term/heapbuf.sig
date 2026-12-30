/*
 * term/heapbuf — the blocks term's views keep their records in:
 * std::collections::block, bounds-checked. Views grow by doubling, so none
 * has a fixed capacity.
 */

mode[functional];

export use[
    Block,
    alloc,
    borrow,
    byte_at,
    bytes_of,
    copy,
    fput,
    fword,
    grow,
    next_cap,
    none,
    put,
    put_byte,
    release,
    text_at,
    word,
    from std::collections::block
];
