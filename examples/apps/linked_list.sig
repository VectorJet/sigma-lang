/*
 * examples/apps/linked_list.sig — a modern, index-linked list.
 *
 * Nodes live in a std::collections::vector. Each node stores the index of
 * the next node, so vector growth never invalidates links. -1 is null.
 * This keeps the data structure safe without raw pointers or manual heap math.
 */

use[std::io];
use[std::alloc::heap];
use[vector_new from std::collections::vector];

store node {
    value: i64;
    next:  i64;
}

func main[] return[i64] {
    mut nodes = vector_new[node][heap::default_allocator[]];

    // Build backwards: tail, middle, then head.
    mut tail: i64 = 0;
    match nodes.push[node[value = 300, next = 0 - 1]] {
        Ok[i] => { set tail = i; },
        Err[e] => { io::eprint[["linked_list: out of memory\n"]]; return 1; },
    };
    mut middle: i64 = 0;
    match nodes.push[node[value = 200, next = tail]] {
        Ok[i] => { set middle = i; },
        Err[e] => { nodes.deinit[]; return 1; },
    };
    mut head: i64 = 0;
    match nodes.push[node[value = 100, next = middle]] {
        Ok[i] => { set head = i; },
        Err[e] => { nodes.deinit[]; return 1; },
    };

    io::print["linked list: "];
    mut current = head;
    mut first   = true;
    limit[current >= 0] {
        expr item = nodes.get[current];
        if[!first] {
            io::print[" -> "];
        };
        io::print[item.value];
        set first   = false;
        set current = item.next;
    };
    io::print[" -> null\n", "nodes: ", nodes.count[], "\n"];

    nodes.deinit[];
    return 0;
}
