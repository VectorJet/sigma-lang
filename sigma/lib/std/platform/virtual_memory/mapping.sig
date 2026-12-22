/*
 * std/platform/virtual_memory/mapping — address-space primitives on Linux
 * (libsig platform), after musl's mmap/munmap/mremap/mprotect/madvise/mlock
 * wrappers and the pieces glibc adds. Everything takes and returns i64
 * addresses; a result is the value, or -errno (std/platform/syscall/errno).
 * All are `isolated` except the cached page size.
 *
 * Flags and protections come from std/platform/linux/consts (PROT_*,
 * MAP_*, MADV_*, MS_*, MREMAP_*); the few that differ by target
 * (MAP_32BIT on amd64, PROT_BTI / PROT_MTE on arm64) come from
 * std/platform/linux/select.
 *
 *   expr p = mapping::map_anon[65536, consts::PROT_READ | consts::PROT_WRITE];
 *   ...  mapping::unmap[p, 65536];
 */

mode[functional];

use[std::platform::linux::consts];
use[std::platform::linux::select];
use[std::platform::linux::auxv];
use[std::platform::syscall::calls];
use[std::platform::syscall::errno];

// ---- page size ---------------------------------------------------------------------------------------

// from the auxiliary vector (arm64 kernels may use 16 or 64 KiB pages), else
// 4096. effect[none]: reading the vector may open /proc/self/auxv, but the
// answer is a constant of the machine, not something a caller must grant
isolated effect[none] func page_size_uncached[] return[i64] {
    @unsafe {
        expr p = auxv::get[consts::AT_PAGESZ];
        if[p > 0] {
            return p;
        };
        return 1 << select::PAGE_SHIFT_DEFAULT[];
    };
}

mut g_page_size: i64 = 0;

// the page size, read once (not `isolated`: it keeps a cache; threads call
// page_size_uncached, or take the value before they start)
func page_size[] return[i64] {
    if[g_page_size == 0] {
        set g_page_size = page_size_uncached[];
    };
    return g_page_size;
}

isolated func round_up_to[n: i64, page: i64] return[i64] {
    return (n + page - 1) & (0 - page);
}

isolated func round_down_to[n: i64, page: i64] return[i64] {
    return n & (0 - page);
}

func round_up[n: i64] return[i64] {
    return round_up_to[n, page_size[]];
}

func round_down[n: i64] return[i64] {
    return round_down_to[n, page_size[]];
}

// how many pages hold n bytes
func pages_for[n: i64] return[i64] {
    return round_up[n] / page_size[];
}

// ---- mapping -------------------------------------------------------------------------------------------

const RW: i64           = 3;  // PROT_READ | PROT_WRITE
const RX: i64           = 5;  // PROT_READ | PROT_EXEC
const RWX: i64          = 7;
const ANON_PRIVATE: i64 = 34; // MAP_PRIVATE | MAP_ANONYMOUS

isolated func map[at: i64, len: i64, prot: i64, flags: i64, fd: i64, off: i64] return[i64] {
    return calls::sys_mmap[at, len, prot, flags, fd, off];
}

// fresh zeroed private memory
isolated func map_anon[len: i64, prot: i64] return[i64] {
    return calls::sys_mmap[0, len, prot, ANON_PRIVATE, 0 - 1, 0];
}

// the same, at exactly `at` (replacing whatever is there: MAP_FIXED)
isolated func map_anon_fixed[at: i64, len: i64, prot: i64] return[i64] {
    return calls::sys_mmap[at, len, prot, ANON_PRIVATE | consts::MAP_FIXED, 0 - 1, 0];
}

// at `at` only if the range is free (MAP_FIXED_NOREPLACE); -EEXIST otherwise
isolated func map_anon_noreplace[at: i64, len: i64, prot: i64] return[i64] {
    return calls::sys_mmap[at, len, prot, ANON_PRIVATE | consts::MAP_FIXED_NOREPLACE, 0 - 1, 0];
}

// a file (or memfd) range; shared writes reach the file
isolated func map_file[fd: i64, off: i64, len: i64, prot: i64, shared: bool] return[i64] {
    mut kind = consts::MAP_PRIVATE;
    if[shared] {
        set kind = consts::MAP_SHARED;
    };
    return calls::sys_mmap[0, len, prot, kind, fd, off];
}

// memory for a stack: MAP_STACK | MAP_GROWSDOWN is not used (Linux no longer
// grows these reliably); the caller adds guard pages (region.sig)
isolated func map_stack[len: i64] return[i64] {
    return calls::sys_mmap[0, len, RW, ANON_PRIVATE | consts::MAP_STACK, 0 - 1, 0];
}

// huge pages: len a multiple of the huge page size 1 << shift (21 for 2 MiB,
// 30 for 1 GiB); -ENOMEM / -EINVAL when none are reserved
isolated func map_huge[len: i64, shift: i64] return[i64] {
    return calls::sys_mmap[
        0,
        len,
        RW,
        ANON_PRIVATE | consts::MAP_HUGETLB | (shift << consts::MAP_HUGE_SHIFT),
        0 - 1,
        0,
    ];
}

// below 4 GiB (MAP_32BIT) where the architecture has it (amd64); other
// targets return -EOPNOTSUPP
isolated func map_low_4g[len: i64, prot: i64] return[i64] {
    expr flag = select::MAP_32BIT[];
    if[flag == 0] {
        return 0 - errno::EOPNOTSUPP;
    };
    return calls::sys_mmap[0, len, prot, ANON_PRIVATE | flag, 0 - 1, 0];
}

isolated func unmap[at: i64, len: i64] return[i64] {
    return calls::sys_munmap[at, len];
}

isolated func protect[at: i64, len: i64, prot: i64] return[i64] {
    return calls::sys_mprotect[at, len, prot];
}

// resize (and, with MREMAP_MAYMOVE = 1, move) a mapping; the new address
isolated func remap[at: i64, old_len: i64, new_len: i64, flags: i64, new_at: i64] return[i64] {
    return calls::sys_mremap[at, old_len, new_len, flags, new_at];
}

// grow or shrink, moving if it must
isolated func resize[at: i64, old_len: i64, new_len: i64] return[i64] {
    return calls::sys_mremap[at, old_len, new_len, consts::MREMAP_MAYMOVE, 0];
}

// ---- advice, residency, locking ------------------------------------------------------------------------

isolated func advise[at: i64, len: i64, advice: i64] return[i64] {
    return calls::sys_madvise[at, len, advice];
}

// the pages' contents are no longer needed: private anonymous memory reads
// back as zero afterwards
isolated func discard[at: i64, len: i64] return[i64] {
    return calls::sys_madvise[at, len, consts::MADV_DONTNEED];
}

// lazily release (MADV_FREE): the kernel may reclaim the pages when it wants
isolated func release_lazily[at: i64, len: i64] return[i64] {
    return calls::sys_madvise[at, len, consts::MADV_FREE];
}

isolated func will_need[at: i64, len: i64] return[i64] {
    return calls::sys_madvise[at, len, consts::MADV_WILLNEED];
}

isolated func use_huge_pages[at: i64, len: i64] return[i64] {
    return calls::sys_madvise[at, len, consts::MADV_HUGEPAGE];
}

isolated func no_huge_pages[at: i64, len: i64] return[i64] {
    return calls::sys_madvise[at, len, consts::MADV_NOHUGEPAGE];
}

// not inherited by fork's child
isolated func dont_fork[at: i64, len: i64] return[i64] {
    return calls::sys_madvise[at, len, consts::MADV_DONTFORK];
}

// keep the pages in RAM (subject to RLIMIT_MEMLOCK)
isolated func lock[at: i64, len: i64] return[i64] {
    return calls::sys_mlock[at, len];
}

isolated func unlock[at: i64, len: i64] return[i64] {
    return calls::sys_munlock[at, len];
}

isolated func lock_all[flags: i64] return[i64] {
    return calls::sys_mlockall[flags];
}

isolated func unlock_all[] return[i64] {
    return calls::sys_munlockall[];
}

// write a shared mapping back (MS_SYNC 4, MS_ASYNC 1, MS_INVALIDATE 2)
isolated func sync[at: i64, len: i64, flags: i64] return[i64] {
    return calls::sys_msync[at, len, flags];
}

// one byte per page of [at, at+len) at vec: bit 0 set when the page is resident
isolated func residency[at: i64, len: i64, vec: i64] return[i64] {
    return calls::sys_mincore[at, len, vec];
}

// ---- the program break ------------------------------------------------------------------------------------

// set the break; the new break (the old one if the kernel refused). brk(0) reads it.
isolated func brk[at: i64] return[i64] {
    return calls::sys_brk[at];
}

// move the break by n bytes; the previous break, or -ENOMEM
isolated func sbrk[n: i64] return[i64] {
    expr cur = calls::sys_brk[0];
    if[n == 0] {
        return cur;
    };
    expr want = cur + n;
    if[calls::sys_brk[want] != want] {
        return 0 - errno::ENOMEM;
    };
    return cur;
}

// ---- anonymous files ----------------------------------------------------------------------------------------

// a RAM-backed file descriptor (name: NUL-terminated, for /proc only)
isolated func memfd_create[name: i64, flags: i64] return[i64] {
    return calls::sys_memfd_create[name, flags];
}
