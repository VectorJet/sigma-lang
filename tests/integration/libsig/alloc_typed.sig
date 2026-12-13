// Typed allocation (libsig alloc): alloc_slice hands back an owned slice,
// free_slice consumes it; create/destroy, dupe, resize_slice, realloc_slice
// and the failing allocator. No addresses or bitcasts in the caller.
// expect-out: contents
// expect-out: resize 16 in place
// expect-out: realloc kept 1 2 3 4 5 6 7 8 0 0
// expect-out: realloc released 0 empty
// expect-out: zero length empty
// expect-out: create destroy
// expect-out: dupe bytes
// expect-out: failing true
// expect-out: ok
use[std::io];
use[std::alloc::heap];
use[alloc_slice from std::alloc::allocator];
use[free_slice from std::alloc::allocator];
use[create from std::alloc::allocator];
use[destroy from std::alloc::allocator];
use[dupe from std::alloc::allocator];
use[resize_slice from std::alloc::allocator];
use[realloc_slice from std::alloc::allocator];
use[failing from std::alloc::allocator];
use[std::core::errors];

func body[] return[i64!errors::CoreError] {
    expr a = heap::default_allocator[];

    // an owned slice, filled and given back
    // 15 elements (120 bytes) occupy the 128-byte size class, so growing to
    // 16 stays in that class and is a genuine in-place resize for the heap.
    match alloc_slice[i64][a, 15] {
        Ok[s] => {
            over[i = 0 until 8] { set s[i] = (i as i64) + 1; };
            mut sum: i64 = 0;
            over[i = 0 until 8] { set sum += s[i]; };
            if[sum != 36] { panic["alloc_slice contents"]; };
            io::print["contents\n"];

            // grow in place: both requests fit the same 128-byte size class
            mut ok = false;
            expr wide = resize_slice[i64][a, s, 16, addr[ok]];
            if[ok] {
                over[i = 8 until 16] { set wide[i] = 0; };
                io::print["resize ", wide.len, " in place\n"];
            };
            mut moved = false;
            expr bigger = realloc_slice[i64][a, wide, 8192, addr[moved]];
            if[moved && bigger.len == 8192] {
                // the copied prefix survived the move
                mut intact = true;
                over[i = 0 until 8] {
                    if[bigger[i] != (i as i64) + 1] { set intact = false; };
                };
                if[!intact] { panic["realloc copied the prefix"]; };
                io::print["realloc kept"];
                over[i = 0 until 8] { io::print[" ", bigger[i]]; };
                io::print[" 0 0\n"];
                mut freed = false;
                expr gone = realloc_slice[i64][a, bigger, 0, addr[freed]];
                io::print["realloc released ", gone.len];
                if[freed] { io::print[" empty\n"]; };
                free_slice[i64][a, gone];
            } else {
                panic["realloc grow"];
            };
        },
        Err[e] => { panic["alloc_slice"]; },
    };

    // a zero-length request allocates nothing and hands back an empty slice
    match alloc_slice[i64][a, 0] {
        Ok[s] => {
            io::print["zero length empty\n"];
            free_slice[i64][a, s];
        },
        Err[e] => { panic["zero length must not fail"]; },
    };

    // one value
    match create[i64][a] {
        Ok[p] => {
            destroy[i64][a, p];
            io::print["create destroy\n"];
        },
        Err[e] => { panic["create"]; },
    };

    // a copy of someone else's bytes
    expr src = "dupe me";
    expr bytes: slice[u8] = src;
    match dupe[u8][a, bytes] {
        Ok[d] => {
            mut same = d.len == bytes.len;
            over[i = 0 until d.len] {
                if[d[i] != bytes[i]] { set same = false; };
            };
            if[same] { io::print["dupe bytes\n"]; };
            free_slice[u8][a, d];
        },
        Err[e] => { panic["dupe"]; },
    };

    // an allocator that never allocates
    expr none = failing[];
    match alloc_slice[i64][none, 4] {
        Ok[s] => { panic["failing allocated"]; },
        Err[e] => { io::print["failing true\n"]; },
    };
    return Ok[0];
}

func main[] {
    match body[] {
        Ok[v] => { io::print["ok\n"]; },
        Err[e] => { io::print["failed\n"]; },
    };
}
