// std/alloc/general's 36 size classes (16 .. 16384, four per power of two)
// and the process heap's header-free blocks. Every request size across the
// classes gets a block at least that big, disjoint from the others (each is
// filled and checked), aligned as asked; a freed block is reused by the
// next request of its class; the live count is back to 0 at the end. The
// heap's blocks (up to 16 KiB from chunks, larger ones mapped with a
// header) come back intact through free.
// expect-out: classes 36 sizes ok aligned ok reuse ok live 0
// expect-out: heap ok
use[std::io];
use[std::alloc::page];
use[std::alloc::general];
use[std::alloc::heap];

func fill[a: i64, n: i64, v: i64] {
    @unsafe {
        limit[i = 0][i < n][i += 1] { set deref[bitcast[a + i, ptr[u8]]] = ((v + i) & 255) as u8; };
    };
}

// the number of bytes that do not hold their fill
func bad_fill[a: i64, n: i64, v: i64] return[i64] {
    mut bad: i64 = 0;
    @unsafe {
        limit[i = 0][i < n][i += 1] {
            if[deref[bitcast[a + i, ptr[u8]]] != ((v + i) & 255) as u8] { set bad += 1; };
        };
    };
    return bad;
}

func okstr[b: bool] return[str] {
    if[b] {
        return "ok";
    };
    return "bad";
}

func main[] {
    // the classes: distinct sizes, increasing, 16-multiples, <= 25% waste
    mut ncls: i64 = 0;
    mut prev: i64 = 0;
    mut sizes_ok  = true;
    limit[n = 1][n <= 16384][n += 1] {
        expr s = general::class_size[n, 8];
        if[s < n || s % 16 != 0 || (n > 64 && (s - n) * 4 > s)] { set sizes_ok = false; };
        if[s != prev] { set ncls += 1; set prev = s; };
    };
    if[general::class_size[16385, 8] != 0] { set sizes_ok = false; };

    mut g = general::general_new[page::page_allocator[]];
    expr gp = addr[g];
    mut ga = page::page_allocator[];
    @unsafe { set ga = general::general_allocator[bitcast[gp, i64]]; };
    // one block per size step, all live at once, each filled and rechecked
    mut blocks: array[i64, 200];
    mut lens: array[i64, 200];
    mut nb: i64 = 0;
    mut n: i64  = 1;
    limit[n <= 20000 && nb < 200][n = n * 9 / 8 + 1] {
        match ga.alloc_addr[n, 16] {
            Ok[a] => {
                set blocks[nb] = a;
                set lens[nb] = n;
                fill[a, n, nb];
                set nb += 1;
            },
            Err[e] => { set sizes_ok = false; },
        };
    };
    limit[k = 0][k < nb][k += 1] {
        if[bad_fill[blocks[k], lens[k], k] != 0 || (blocks[k] & 15) != 0] { set sizes_ok = false; };
    };
    // alignment past 16: a power-of-two class, aligned to it
    mut aligned = true;
    limit[al = 32][al <= 4096][al = al * 2] {
        match ga.alloc_addr[al / 2 + 3, al] {
            Ok[a] => {
                if[(a & (al - 1)) != 0] { set aligned = false; };
                @unsafe { ga.free[bitcast[a, own voidptr], al / 2 + 3, al]; };
            },
            Err[e] => { set aligned = false; },
        };
    };
    // a freed block is the next one of its class
    mut reuse = false;
    @unsafe {
        ga.free[bitcast[blocks[10], own voidptr], lens[10], 16];
        match ga.alloc_addr[lens[10], 16] {
            Ok[a] => { set reuse = a == blocks[10]; set blocks[10] = a; },
            Err[e] => {},
        };
        limit[k = 0][k < nb][k += 1] { ga.free[bitcast[blocks[k], own voidptr], lens[k], 16]; };
    };
    io::print["classes ", ncls, " sizes ", okstr[sizes_ok], " aligned ", okstr[aligned], " reuse ", okstr[reuse], " live ", gp.deinit[], "\n"];

    // the heap: header-free class blocks and mapped large ones
    mut hb: array[voidptr, 64];
    mut hl: array[i64, 64];
    mut heap_ok = true;
    mut m: i64 = 1;
    limit[k = 0][k < 64][k += 1] {
        set m = m * 5 / 4 + 7;
        set hl[k] = m;
        match heap::malloc[m] {
            Ok[p] => {
                @unsafe { fill[bitcast[p, i64], m, k]; set hb[k] = bitcast[p, voidptr]; };
            },
            Err[e] => { set heap_ok = false; },
        };
    };
    limit[k = 0][k < 64][k += 1] {
        @unsafe {
            if[bad_fill[bitcast[hb[k], i64], hl[k], k] != 0] { set heap_ok = false; };
            heap::free[bitcast[hb[k], own voidptr]];
        };
    };
    io::print["heap ", okstr[heap_ok], "\n"];
}
