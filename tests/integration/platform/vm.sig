// platform/virtual_memory: page size and auxv, mapping, protection, remap,
// advice, residency, locking, memfd, the break, regions (reserve / commit /
// decommit / guards) and executable memory: machine code written at run time,
// the instruction cache flushed, then called.
// expect-out: ok
// flags: -C internals
use[std::io];
use[std::platform::syscall::errno];
use[std::platform::syscall::calls];
use[std::platform::syscall::posix];
use[std::platform::linux::consts];
use[std::platform::linux::auxv];
use[std::platform::linux::arch];
use[std::platform::virtual_memory::mapping];
use[std::platform::virtual_memory::region];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

// a failed call's errno, or 0
func err_of[r: i64] return[i64] {
    return errno::errno_of[r];
}

@unsafe func peek[at: i64] return[i64] {
    return deref[bitcast[at, rawptr], i64];
}

@unsafe func poke[at: i64, v: i64] {
    set deref[bitcast[at, rawptr], i64] = v;
}

@unsafe func main[] {
    // ---- page size and auxv ----
    expr page = mapping::page_size[];
    check[page >= 4096 && (page & (page - 1)) == 0, "the page size is a power of two"];
    check[mapping::page_size_uncached[] == page && auxv::get[consts::AT_PAGESZ] == page, "auxv agrees"];
    check[mapping::round_up_to[1, page] == page && mapping::round_up_to[page, page] == page && mapping::round_down_to[page + 1, page] == page, "rounding"];
    check[mapping::pages_for[1] == 1 && mapping::pages_for[page + 1] == 2 && mapping::round_up[0] == 0, "pages_for"];
    check[auxv::get[consts::AT_UID] == calls::sys_getuid[] && auxv::get[consts::AT_GID] == calls::sys_getgid[], "auxv uid / gid"];
    check[auxv::clock_ticks[] > 0 && auxv::random_bytes_addr[] != 0 && auxv::get[123456] == 0, "auxv clock ticks / random / unknown"];

    // ---- map, use, unmap ----
    expr len = page * 4;
    expr m = mapping::map_anon[len, mapping::RW];
    check[!errno::is_error[m] && m % page == 0, "map_anon"];
    check[peek[m] == 0 && peek[m + len - 8] == 0, "fresh memory is zero"];
    poke[m, 1234];
    poke[m + len - 8, 5678];
    check[peek[m] == 1234 && peek[m + len - 8] == 5678, "read / write"];

    // protection: read-only still reads; changing it back lets writes through
    check[mapping::protect[m, page, consts::PROT_READ] == 0 && peek[m] == 1234, "protect read-only"];
    check[mapping::protect[m, page, mapping::RW] == 0, "protect read/write"];
    poke[m, 99];
    check[peek[m] == 99, "writable again"];
    check[err_of[mapping::protect[m + 1, page, mapping::RW]] == errno::EINVAL, "an unaligned address is EINVAL"];
    check[err_of[mapping::protect[m, page, 1 << 20]] == errno::EINVAL, "an invalid protection is EINVAL"];

    // discarding private anonymous pages zeroes them
    check[mapping::discard[m, len] == 0 && peek[m] == 0 && peek[m + len - 8] == 0, "discard reads back as zero"];
    poke[m + page, 31337];
    check[mapping::release_lazily[m, len] == 0 || err_of[mapping::release_lazily[m, len]] == errno::EINVAL, "MADV_FREE (or not supported)"];
    check[mapping::will_need[m, len] == 0 && mapping::advise[m, len, consts::MADV_RANDOM] == 0 && mapping::advise[m, len, consts::MADV_NORMAL] == 0, "advice"];
    // the kernel says EINVAL; qemu-user's madvise ignores advice it does not know
    expr bad_advice = mapping::advise[m, len, 9999];
    check[bad_advice == 0 || err_of[bad_advice] == errno::EINVAL, "bad advice"];

    // residency: a touched page is resident
    poke[m + 2 * page, 7];
    mut vec: array[u8, 8];
    check[mapping::residency[m, len, bitcast[addr[vec[0]], i64]] == 0 && (vec[2] & 1) == 1, "mincore sees the touched page"];

    // resize: the contents move with a mapping that grows
    poke[m, 4242];
    expr bigger = mapping::resize[m, len, len * 4];
    check[!errno::is_error[bigger] && peek[bigger] == 4242, "mremap keeps the data"];
    check[peek[bigger + len * 4 - 8] == 0, "and the new part is zero"];
    expr smaller = mapping::resize[bigger, len * 4, page];
    // the kernel shrinks in place; qemu-user may move it. Either way the data is at the returned address.
    check[!errno::is_error[smaller] && peek[smaller] == 4242, "shrinking keeps the data"];
    check[mapping::unmap[smaller, page] == 0, "unmap"];
    check[err_of[mapping::unmap[smaller + 1, page]] == errno::EINVAL, "unmap of a misaligned address"];

    // fixed placement: take an address, then ask for it again
    expr f1 = mapping::map_anon[page, mapping::RW];
    check[mapping::map_anon_noreplace[f1, page, mapping::RW] == 0 - errno::EEXIST, "NOREPLACE refuses a used range"];
    check[mapping::map_anon_fixed[f1, page, mapping::RW] == f1, "FIXED takes it over"];
    check[mapping::unmap[f1, page] == 0, "unmap fixed"];
    check[mapping::map_anon_noreplace[f1, page, mapping::RW] == f1 && mapping::unmap[f1, page] == 0, "and a freed range can be taken with NOREPLACE"];

    // locking: allowed within RLIMIT_MEMLOCK, otherwise EPERM / ENOMEM
    expr lk = mapping::map_anon[page, mapping::RW];
    expr lr = mapping::lock[lk, page];
    check[lr == 0 || err_of[lr] == errno::EPERM || err_of[lr] == errno::ENOMEM, "mlock"];
    if[lr == 0] {
        check[mapping::unlock[lk, page] == 0, "munlock"];
    };
    mapping::unmap[lk, page];

    // the 4 GiB-low mapping exists on amd64 only
    expr low = mapping::map_low_4g[page, mapping::RW];
    if[errno::is_error[low]] {
        check[err_of[low] == errno::EOPNOTSUPP || err_of[low] == errno::ENOMEM, "map_low_4g is unsupported here"];
    } else {
        // the kernel places it below 4 GiB; qemu-user (the test host) ignores MAP_32BIT,
        // so only the mapping itself is checked here
        check[low % page == 0, "a MAP_32BIT mapping"];
        mapping::unmap[low, page];
    };

    // huge pages: none are reserved on most machines
    expr hp = mapping::map_huge[2097152, 21];
    check[!errno::is_error[hp] || err_of[hp] == errno::ENOMEM || err_of[hp] == errno::EINVAL || err_of[hp] == errno::ENOSPC, "huge pages: mapped or not available"];
    if[!errno::is_error[hp]] { mapping::unmap[hp, 2097152]; };

    // ---- a memory-backed file, shared ----
    expr fd = mapping::memfd_create[bitcast["sigma_vm\0".data, i64], 0];
    check[fd >= 0, "memfd_create"];
    check[calls::sys_ftruncate[fd, page] == 0, "size the memfd"];
    expr sh = mapping::map_file[fd, 0, page, mapping::RW, true];
    check[!errno::is_error[sh], "map the memfd shared"];
    poke[sh, 0x1122334455667788];
    check[mapping::sync[sh, page, consts::MS_SYNC] == 0, "msync"];
    mut back: array[i64, 1];
    check[calls::sys_pread64[fd, bitcast[addr[back[0]], i64], 8, 0] == 8 && back[0] == 0x1122334455667788, "the write reached the file"];
    expr pv = mapping::map_file[fd, 0, page, consts::PROT_READ, false];
    check[!errno::is_error[pv] && peek[pv] == 0x1122334455667788, "a private mapping sees it"];
    mapping::unmap[pv, page]; mapping::unmap[sh, page]; calls::sys_close[fd];

    // ---- the program break ----
    expr b0 = mapping::brk[0];
    check[b0 > 0, "brk(0)"];
    expr old_brk = mapping::sbrk[page];
    check[old_brk == b0 && mapping::brk[0] == b0 + page, "sbrk moves the break"];
    poke[old_brk, 8];
    check[peek[old_brk] == 8 && mapping::sbrk[0 - page] == b0 + page && mapping::brk[0] == b0, "and back"];

    // ---- regions ----
    match region::region_reserve[page * 16] {
        Err[e] => { check[false, "reserve"]; },
        Ok[r0] => {
            mut r = r0;
            check[r.len == page * 16 && r.contains[r.start] && !r.contains[r.end[]], "a reserved region"];
            match r.commit[0, page * 2] { Ok[x] => {}, Err[e] => { check[false, "commit"]; }, };
            poke[r.start, 11];
            poke[r.start + page * 2 - 8, 22];
            check[peek[r.start] == 11 && peek[r.start + page * 2 - 8] == 22, "committed memory works"];
            match r.decommit[0, page * 2] { Ok[x] => {}, Err[e] => { check[false, "decommit"]; }, };
            match r.commit[0, page] { Ok[x] => {}, Err[e] => { check[false, "recommit"]; }, };
            check[peek[r.start] == 0, "decommitted memory comes back zero"];
            match r.commit[0, page * 1000] { Ok[x] => { check[false, "commit past the end"]; }, Err[e] => {}, };
            match r.release[] { Ok[x] => {}, Err[e] => { check[false, "release"]; }, };
        },
    };
    match region::region_guarded[page * 2] {
        Err[e] => { check[false, "guarded"]; },
        Ok[g] => {
            poke[g.start, 1];
            poke[g.start + g.len - 8, 2];
            check[peek[g.start] == 1 && peek[g.start + g.len - 8] == 2, "the usable part of a guarded region"];
            // the guard pages refuse access: protect them readable to prove they are separate pages
            check[mapping::protect[g.start - page, page, consts::PROT_READ] == 0 && peek[g.start - page] == 0, "a guard page below is its own page"];
            check[mapping::protect[g.start - page, page, 0] == 0, "and inaccessible again"];
            check[region::release_guarded[g] == 0, "release with the guards"];
        },
    };

    // ---- executable memory: generate code, flush, run ----
    mut un: array[u8, 390];
    calls::sys_uname[bitcast[addr[un[0]], i64]];
    expr m0 = un[260];
    match region::region_for_code[page] {
        Err[e] => { check[false, "code region"]; },
        Ok[cr] => {
            // return 42, in each target's machine code
            if[m0 == 120] {                       // x86-64: mov eax, 42 ; ret
                set deref[bitcast[cr.start, rawptr], u8] = 0xB8;              // mov eax, imm32
                set deref[bitcast[cr.start + 1, rawptr], u32] = 42;
                set deref[bitcast[cr.start + 5, rawptr], u8] = 0xC3;          // ret
            } elif[m0 == 97] {                    // aarch64: movz x0, #42 ; ret
                set deref[bitcast[cr.start, rawptr], u32] = 0xD2800540;
                set deref[bitcast[cr.start + 4, rawptr], u32] = 0xD65F03C0;
            } else {                              // riscv64: addi a0, zero, 42 ; ret
                set deref[bitcast[cr.start, rawptr], u32] = 0x02A00513;
                set deref[bitcast[cr.start + 4, rawptr], u32] = 0x00008067;
            };
            match cr.make_executable[0, 16] { Ok[x] => {}, Err[e] => { check[false, "make_executable"]; }, };
            expr fp = bitcast[cr.start, func[] return[i64]];
            check[fp[] == 42, "generated code ran and returned 42"];
            // patch it and run it again: writable, edit, executable, flush
            match cr.make_writable[0, 16] { Ok[x] => {}, Err[e] => { check[false, "make_writable"]; }, };
            if[m0 == 120] {
                set deref[bitcast[cr.start + 1, rawptr], u8] = 7;
            } elif[m0 == 97] {
                set deref[bitcast[cr.start, rawptr], u32] = 0xD28000E0;      // movz x0, #7
            } else {
                set deref[bitcast[cr.start, rawptr], u32] = 0x00700513;      // addi a0, zero, 7
            };
            match cr.make_executable[0, 16] { Ok[x] => {}, Err[e] => { check[false, "make_executable again"]; }, };
            check[fp[] == 7, "patched code ran and returned 7"];
            cr.release[];
        },
    };
    arch::cpu_relax[];
    io::print["ok\n"];
}
