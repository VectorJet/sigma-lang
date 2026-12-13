/*
 * std/platform/virtual_memory/region — address-space regions (libsig
 * platform): reserve a range without committing memory, commit and decommit
 * parts of it, guard its edges, and make it executable for generated code.
 * The way allocators, stacks and JITs use mmap, over mapping.sig.
 *
 *   mut r = region_reserve[1048576];        // PROT_NONE, no memory yet
 *   r.commit[0, 65536];                           // the first 64 KiB, read/write
 *   ... r.start + offset ...
 *   r.decommit[0, 65536];                         // back to nothing, contents gone
 *   r.release[];
 *
 * A region records its start, length and what it was last protected as; the
 * operations take offsets from the start. Offsets and lengths are rounded out to
 * whole pages.
 */

mode[functional];

use[std::core::errors];
use[std::platform::linux::consts];
use[std::platform::linux::arch];
use[std::platform::syscall::errno];
use[std::platform::virtual_memory::mapping];

store region {
    internal mut start: i64;
    internal mut len:   i64;

    // the first address and the size, in bytes (an address is just a number: using it needs unsafe)
    op first_address[self: region] return[i64] {
        return self.start;
    }

    op byte_len[self: region] return[i64] {
        return self.len;
    }

    // [off, off+len) lies inside the region
    op covers[self: region, off: i64, len: i64] return[bool] {
        return off >= 0 && len >= 0 && off <= self.len - len;
    }

    op end[self: region] return[i64] {
        return self.start + self.len;
    }

    op contains[self: region, at: i64] return[bool] {
        return at >= self.start && at < self.start + self.len;
    }

    // change the protection of [off, off+len) to read and/or write (PROT_READ 1,
    // PROT_WRITE 2; 0 removes access). The range must lie inside the region and
    // the execute bit is refused (make_executable is the unsafe route to code).
    op protect[self: region, off: i64, len: i64, prot: i64] return[i64!errors::CoreError] {
        if[!self.covers[off, len]] {
            return Err[errors::CoreError.OutOfBounds];
        };
        if[prot < 0 || prot > 3] {
            return Err[errors::CoreError.InvalidArgument];
        };
        @unsafe {
            return self.protect_unchecked[off, len, prot];
        };
    }

    // change the protection of [off, off+len) to any PROT_* bits
    // unsafe: platform boundary: raw syscall, ABI or kernel structure layout
    private @unsafe op protect_unchecked[self: region, off: i64, len: i64, prot: i64] return[i64!errors::CoreError] {
        expr lo = mapping::round_down[self.start + off];
        expr hi = mapping::round_up[self.start + off + len];
        return errors::check_syscall[mapping::protect[lo, hi - lo, prot]];
    }

    // make [off, off+len) usable: read/write. The range must lie inside the region.
    op commit[self: region, off: i64, len: i64] return[i64!errors::CoreError] {
        if[!self.covers[off, len]] {
            return Err[errors::CoreError.OutOfBounds];
        };
        @unsafe {
            return self.protect_unchecked[off, len, 3];
        };
    }

    // give the memory back to the system and make the range inaccessible; a
    // later commit sees zeroes. The range must lie inside the region.
    op decommit[self: region, off: i64, len: i64] return[i64!errors::CoreError] {
        if[!self.covers[off, len]] {
            return Err[errors::CoreError.OutOfBounds];
        };
        expr lo = mapping::round_down[self.start + off];
        expr hi = mapping::round_up[self.start + off + len];
        errors::check_syscall[mapping::discard[lo, hi - lo]]?;
        return errors::check_syscall[mapping::protect[lo, hi - lo, 0]];
    }

    // code that was just written there: read + execute, and the instruction
    // cache brought up to date (off, len: the bytes that hold code)
    // unsafe: platform boundary: raw syscall, ABI or kernel structure layout
    @unsafe op make_executable[self: region, off: i64, len: i64] return[i64!errors::CoreError] {
        self.protect_unchecked[off, len, 5]?;
        arch::flush_icache[self.start + off, len];
        return Ok[0];
    }

    // back to writable (to patch the code); execute is dropped
    // unsafe: platform boundary: raw syscall, ABI or kernel structure layout
    @unsafe op make_writable[self: region, off: i64, len: i64] return[i64!errors::CoreError] {
        return self.protect_unchecked[off, len, 3];
    }

    // unmap the whole region; the handle is consumed
    op release[self: own region] return[i64!errors::CoreError] {
        return errors::check_syscall[mapping::unmap[self.start, self.len]];
    }
}

// address space with no access and no memory behind it yet (len rounded up to pages)
func region_reserve[len: i64] return[own region!errors::CoreError] {
    expr n = mapping::round_up[len];
    expr p = mapping::map[0, n, 0, consts::MAP_PRIVATE | consts::MAP_ANONYMOUS | consts::MAP_NORESERVE, 0 - 1, 0];
    if[errno::is_error[p]] {
        return Err[errors::from_errno[0 - p]];
    };
    return Ok[region[start = p, len = n]];
}

// read/write memory, committed from the start
private @unsafe func region_alloc[len: i64] return[region!errors::CoreError] {
    expr n = mapping::round_up[len];
    expr p = mapping::map_anon[n, 3];
    if[errno::is_error[p]] {
        return Err[errors::from_errno[0 - p]];
    };
    return Ok[region[start = p, len = n]];
}

// read/write memory with an inaccessible guard page below and above: an
// access that runs off either end faults instead of corrupting a neighbour.
// The region it returns is the usable part.
func region_guarded[len: i64] return[own region!errors::CoreError] {
    expr page = mapping::page_size[];
    expr n    = mapping::round_up[len];
    expr p = mapping::map[
        0,
        n + 2 * page,
        0,
        consts::MAP_PRIVATE | consts::MAP_ANONYMOUS | consts::MAP_NORESERVE,
        0 - 1,
        0,
    ];
    if[errno::is_error[p]] {
        return Err[errors::from_errno[0 - p]];
    };
    expr r = mapping::protect[p + page, n, 3];
    if[r < 0] {
        mapping::unmap[p, n + 2 * page];
        return Err[errors::from_errno[0 - r]];
    };
    return Ok[region[start = p + page, len = n]];
}

// unmap a region from region_guarded together with its guard pages
func release_guarded[r: own region] return[i64] {
    expr page = mapping::page_size[];
    return mapping::unmap[r.start - page, r.len + 2 * page];
}

// writable memory to put code in; follow with make_executable
// unsafe: platform boundary: raw syscall, ABI or kernel structure layout
@unsafe func region_for_code[len: i64] return[own region!errors::CoreError] {
    return region_alloc[len];
}
