// libsig collections: vector, hashmap, hashset, stack, queue, ring, tree.
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::alloc::allocator];
use[std::alloc::page];
use[std::alloc::general];
use[std::alloc::fixed];
use[vector_new from std::collections::vector];
use[hashmap_i64 from std::collections::hashmap];
use[hashmap_str from std::collections::hashmap];
use[hashset_i64 from std::collections::hashset];
use[hashset_str from std::collections::hashset];
use[stack_new from std::collections::stack];
use[queue_new from std::collections::queue];
use[ring_new from std::collections::ring];
use[tree_i64 from std::collections::tree];
use[tree_str from std::collections::tree];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

@unsafe func main[] {
    mut g = general::general_new[page::page_allocator[]];
    expr gp = addr[g];
    expr ga = general::general_allocator[bitcast[gp, i64]];

    // ---- vector ----
    mut xs = vector_new[i64][ga];
    check[xs.is_empty[] && xs.count[] == 0, "new vector is empty"];
    over[i = 0 until 1000] {
        match xs.push[i * 3] { Ok[ix] => { check[ix == i, "push returns the index"]; }, Err[e] => { check[false, "push failed"]; }, };
    };
    check[xs.count[] == 1000 && xs.get[999] == 2997 && xs.last[] == 2997, "vector contents"];
    xs.put[5, 77];
    check[xs.get[5] == 77 && deref[bitcast[xs.at[5], ptr[i64]]] == 77, "put / at"];
    check[xs.pop[] == 2997 && xs.count[] == 999, "pop"];
    xs.insert[0, 1111];
    xs.insert[xs.count[], 2222];
    check[xs.get[0] == 1111 && xs.get[1] == 0 && xs.last[] == 2222 && xs.count[] == 1001, "insert at both ends"];
    check[xs.remove_at[0] == 1111 && xs.get[0] == 0 && xs.count[] == 1000, "remove_at keeps order"];
    check[xs.swap_remove[0] == 0 && xs.get[0] == 2222 && xs.count[] == 999, "swap_remove moves the last"];
    match xs.insert[5000, 1] { Ok[ix] => { check[false, "insert out of range"]; }, Err[e] => {}, };
    expr items = xs.items[];
    check[items.len == 999 && items[0] == 2222 && items[1] == 3, "items view"];
    xs.clear[];
    check[xs.is_empty[], "clear"];
    xs.deinit[];
    // elements may be str (copied bytewise: the views, not the bytes)
    mut names = vector_new[str][ga];
    names.push["alpha"];
    names.push["beta"];
    check[names.get[1].len == 4 && names.get[0][0] == 97, "vector of str"];
    names.deinit[];

    // ---- hashmap ----
    mut m = hashmap_i64[i64][ga];
    over[i = 0 until 2000] {
        match m.put[i * 7, i] { Ok[was] => { check[!was, "fresh key"]; }, Err[e] => { check[false, "put failed"]; }, };
    };
    check[m.count[] == 2000 && m.get_or[7 * 1234, 0 - 1] == 1234 && m.get_or[3, 0 - 1] == 0 - 1, "hashmap lookups"];
    match m.put[14, 9999] { Ok[was] => { check[was, "replacing reports true"]; }, Err[e] => { check[false, "replace"]; }, };
    check[m.get_or[14, 0] == 9999 && m.count[] == 2000, "replace keeps the count"];
    check[m.get_ptr[14] != 0 && deref[bitcast[m.get_ptr[14], ptr[i64]]] == 9999 && m.get_ptr[15] == 0, "get_ptr"];
    over[i = 0 until 1000] { check[m.remove[i * 7], "remove present"]; };
    check[!m.remove[0] && m.count[] == 1000, "remove absent / count"];
    check[!m.contains[7] && m.contains[7 * 1500], "after removal"];
    // tombstones are reused and do not break probing
    over[i = 0 until 1000] { m.put[i * 7, i + 1]; };
    check[m.count[] == 2000 && m.get_or[7 * 999, 0] == 1000 && m.get_or[0, 0] == 1, "reinsert over tombstones"];
    mut total: i64 = 0;
    mut seen: i64 = 0;
    mut sl = m.next_slot[0];
    limit[sl >= 0] {
        set total += m.key_at[sl];
        set seen += 1;
        set sl = m.next_slot[sl + 1];
    };
    check[seen == 2000 && total == 7 * (1999 * 2000 / 2), "iteration visits every entry once"];
    m.clear[];
    check[m.count[] == 0 && !m.contains[7 * 1500], "clear"];
    m.put[1, 1];
    check[m.get_or[1, 0] == 1, "usable after clear"];
    m.deinit[];
    // churn: many insert/remove cycles never fill the table with tombstones
    mut cm = hashmap_i64[i64][ga];
    over[i = 0 until 5000] { cm.put[i, i]; check[cm.remove[i], "churn remove"]; };
    check[cm.count[] == 0, "churn leaves it empty"];
    cm.deinit[];
    mut sm = hashmap_str[i64][ga];
    sm.put["one", 1];
    sm.put["two", 2];
    sm.put["three", 3];
    check[sm.get_or["two", 0] == 2 && sm.get_or["four", 0 - 1] == 0 - 1 && sm.contains["three"], "str keys"];
    sm.deinit[];

    // ---- hashset ----
    mut hs = hashset_i64[ga];
    over[i = 0 until 300] { hs.insert[i % 100]; };
    check[hs.count[] == 100 && hs.contains[99] && !hs.contains[100], "set dedups"];
    match hs.insert[5] { Ok[fresh] => { check[!fresh, "insert existing is false"]; }, Err[e] => {}, };
    match hs.insert[500] { Ok[fresh] => { check[fresh, "insert new is true"]; }, Err[e] => {}, };
    check[hs.remove[5] && !hs.remove[5] && !hs.contains[5], "set remove"];
    hs.deinit[];
    mut ss = hashset_str[ga];
    ss.insert["x"]; ss.insert["y"]; ss.insert["x"];
    check[ss.count[] == 2 && ss.contains["y"], "str set"];
    ss.deinit[];

    // ---- stack ----
    mut st = stack_new[i64][ga];
    over[i = 0 until 100] { st.push[i]; };
    check[st.count[] == 100 && st.peek[] == 99 && st.pop[] == 99 && st.pop[] == 98 && st.count[] == 98, "stack lifo"];
    st.clear[];
    check[st.is_empty[], "stack clear"];
    st.deinit[];

    // ---- queue ----
    mut q = queue_new[i64][ga];
    over[i = 0 until 5] { q.push_back[i]; };
    check[q.front[] == 0 && q.back[] == 4 && q.get[2] == 2, "queue fifo"];
    check[q.pop_front[] == 0 && q.pop_front[] == 1, "pop_front"];
    over[i = 5 until 30] { q.push_back[i]; };      // wraps and grows while wrapped
    check[q.count[] == 28 && q.front[] == 2 && q.back[] == 29, "wrap and grow"];
    q.push_front[100];
    q.push_front[101];
    check[q.front[] == 101 && q.get[1] == 100 && q.get[2] == 2 && q.pop_back[] == 29 && q.count[] == 29, "deque ends"];
    mut order_ok = true;
    mut prev: i64 = 0 - 1;
    q.pop_front[];
    q.pop_front[];
    limit[!q.is_empty[]] {
        expr v = q.pop_front[];
        if[v != prev + 1 && prev >= 0] { set order_ok = false; };
        set prev = v;
    };
    check[order_ok && prev == 28, "drains in order"];
    // steady-state use never grows past the working set
    over[i = 0 until 10000] { q.push_back[i]; q.pop_front[]; };
    check[q.is_empty[], "interleaved push/pop"];
    q.deinit[];

    // ---- ring ----
    mut rb: array[i64, 4];
    mut r = ring_new[i64][bitcast[addr[rb[0]], i64], 4];
    check[r.is_empty[] && r.capacity[] == 4, "new ring"];
    check[r.push[1] && r.push[2] && r.push[3] && r.push[4] && !r.push[5] && r.is_full[], "push until full"];
    check[r.pop[] == 1 && r.push[5] && r.get[0] == 2 && r.get[3] == 5, "wraps around"];
    check[r.push_overwrite[6] && r.pop[] == 3 && r.peek[] == 4 && r.count[] == 3, "overwrite drops the oldest"];
    mut loose: array[i64, 3];
    mut r3 = ring_new[i64][bitcast[addr[loose[0]], i64], 3];
    over[i = 0 until 10] { r3.push_overwrite[i]; };
    check[r3.get[0] == 7 && r3.get[2] == 9 && r3.count[] == 3, "sliding window of 3"];
    check[r3.push_overwrite[10] && r3.get[0] == 8 && r3.get[2] == 10, "overwrite reports the drop"];
    r.clear[];
    check[r.is_empty[], "ring clear"];

    // ---- tree ----
    mut t = tree_i64[i64][ga];
    over[i = 0 until 1000] { t.put[(i * 37) % 1000, i]; };
    check[t.count[] == 1000, "tree count"];
    check[t.height[] <= 14, "tree is balanced (log n)"];
    mut n = t.first_node[];
    mut pk: i64 = 0 - 1;
    mut sorted = true;
    mut visited: i64 = 0;
    limit[n != 0] {
        expr kk = t.node_key[n];
        if[kk <= pk] { set sorted = false; };
        set pk = kk;
        set visited += 1;
        set n = t.next_node[kk];
    };
    check[sorted && visited == 1000 && pk == 999, "in-order iteration"];
    check[t.node_key[t.first_node[]] == 0 && t.node_key[t.last_node[]] == 999, "first / last"];
    check[t.node_key[t.prev_node[500]] == 499 && t.next_node[999] == 0 && t.prev_node[0] == 0, "prev / next at the ends"];
    match t.put[500, 12345] { Ok[was] => { check[was, "tree replace"]; }, Err[e] => { check[false, "tree put"]; }, };
    check[t.get_or[500, 0] == 12345 && t.count[] == 1000, "replace keeps the count"];
    over[i = 0 until 1000] { if[i % 3 != 0] { check[t.remove[i], "tree remove present"]; }; };
    check[!t.remove[1] && t.count[] == 334, "tree remove absent / count"];
    check[t.height[] <= 11, "still balanced after removals"];
    check[t.node_key[t.ceil_node[1]] == 3 && t.node_key[t.ceil_node[3]] == 3 && t.ceil_node[1000] == 0, "ceil"];
    check[t.contains[999] && !t.contains[998], "membership"];
    mut c: i64 = 0;
    set n = t.first_node[];
    limit[n != 0] { set c += 1; set n = t.next_node[t.node_key[n]]; };
    check[c == 334, "iteration after removals"];
    over[i = 0 until 1000] { t.remove[i]; };
    check[t.is_empty[] && t.first_node[] == 0 && t.height[] == 0, "tree emptied"];
    t.deinit[];
    mut ts = tree_str[i64][ga];
    ts.put["pear", 3];
    ts.put["apple", 1];
    ts.put["fig", 2];
    check[ts.node_key[ts.first_node[]].len == 5 && ts.node_key[ts.last_node[]].len == 4 && ts.get_or["fig", 0] == 2, "str keys in order"];
    ts.deinit[];

    // ---- allocation failure surfaces as an error, not a crash ----
    mut fb: array[u8, 256];
    mut fx = fixed::fixed_new[bitcast[addr[fb[0]], i64], 256];
    expr fxp = addr[fx];
    expr fa = fixed::fixed_allocator[bitcast[fxp, i64]];
    mut tiny = vector_new[i64][fa];
    mut failed = false;
    over[i = 0 until 100] {
        match tiny.push[i] { Ok[ix] => {}, Err[e] => { set failed = true; }, };
    };
    check[failed, "vector push reports out of memory"];
    mut tm = hashmap_i64[i64][fa];
    mut mfail = false;
    over[i = 0 until 100] {
        match tm.put[i, i] { Ok[was] => {}, Err[e] => { set mfail = true; }, };
    };
    check[mfail, "hashmap put reports out of memory"];

    // nothing leaked from the general allocator
    check[gp.deinit[] == 0, "no leaks"];
    io::print["ok\n"];
}
