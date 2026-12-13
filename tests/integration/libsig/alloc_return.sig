// A chunked general allocator (the process heap's) gives memory back: when
// the last block of a chunk is freed the chunk leaves its class for a pool
// any class can reuse, the first 4 stay resident and the rest are discarded
// (their pages go back to the system and read as zero when reused). Blocks
// across several classes fill a few dozen chunks; once all are freed every
// chunk but the classes' current ones is in the pool, at most 4 resident,
// and a new allocation is served from it (leaving 3 resident).
// expect-out: pool true resident 196608 reuse true live 0
use[std::io];
use[std::alloc::page];
use[std::alloc::general];

func main[] {
    mut g = general::general_new_chunked[page::page_allocator[]];
    expr gp = addr[g];
    mut ga = page::page_allocator[];
    @unsafe { set ga = general::general_allocator[bitcast[gp, i64]]; };
    mut bs: array[i64, 20000];
    limit[i = 0][i < 20000][i += 1] {
        match ga.alloc_addr[48 + (i % 3) * 200, 16] {
            Ok[a] => { set bs[i] = a; },
            Err[e] => { io::print["alloc failed\n"]; return; },
        };
    };
    limit[i = 0][i < 20000][i += 1] {
        @unsafe { ga.free[bitcast[bs[i], own voidptr], 48 + (i % 3) * 200, 16]; };
    };
    expr pooled = general::empty_chunks[gp];
    mut reuse = false;
    match ga.alloc_addr[1000, 16] {
        Ok[a] => {
            set reuse = general::empty_chunks[gp] == pooled - 1;
            @unsafe { ga.free[bitcast[a, own voidptr], 1000, 16]; };
        },
        Err[e] => {},
    };
    io::print["pool ", pooled > 10, " resident ", general::resident_empty[gp], " reuse ", reuse, " live ", gp.deinit[], "\n"];
}
