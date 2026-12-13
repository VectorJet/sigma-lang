/*
 * std/build — the per-file build settings (book 24.12).
 *
 * This module is the schema of the settings a file may give itself with
 * @build[key = value, ...] and a build file may give a set of files with
 * files["glob", key = value, ...]. The compiler has no list of its own: it
 * reads this file, and every `store[enum]` below is one setting. The key is
 * the store's name in lower case, and the values are the variant names:
 *
 *   @build[opt = O2]            Opt.O2
 *   @build[debug = Off]         Debug.Off
 *   @build[bounds = Unchecked]  Bounds.Unchecked
 *   @build[contracts = Off]     Contracts.Off
 *   @build[simd = Avx2]         Simd.Avx2
 *
 * A new setting is a new enum here plus what the compiler does with it; a
 * new value of an existing setting is a new variant (and, again, its
 * meaning in the compiler). An unknown key or value is D052, as is a
 * conflict between two sources.
 *
 * The helpers for build programs live beside it, as their own modules (this
 * file stays the schema: the compiler reads every store[enum] in it):
 *
 *   std::build::stale    needs_rebuild / needs_rebuild1 (nob_needs_rebuild)
 *   std::build::walk     walk a tree with Continue / Skip / Stop (nob_walk_dir)
 *   std::build::log      info / warn / error with levels and a handler (nob_log)
 *   std::build::rebuild  rebuild_self: recompile and re-run when stale
 *
 * Commands, pools and pipes are std::process::{cmd, proc, chain}.
 *
 * Programs can use the same enums (for instance a build step or a comptime
 * check that wants to name a level) and describe[] for their spelling.
 */

// the optimization level of one file: sigil's -O0, -O1, -O2
store[enum] Opt {
    O0;
    O1;
    O2;
}

// debug information for one file: DWARF lines and variables (-g)
store[enum] Debug {
    On;
    Off;
}

// the runtime bounds checks of indexing and slicing (R001); Unchecked is
// -C bounds-check=off for this file only (book 27.5.1)
store[enum] Bounds {
    Checked;
    Unchecked;
}

// contract checks: requires / ensures / invariant (book 17.4); Off is
// -Z contract-off for this file only
store[enum] Contracts {
    On;
    Off;
}

// the widest vectors the file's code may use: Avx2 lets sigil use 32-byte
// ymm registers on amd64; other targets ignore it
store[enum] Simd {
    Base;
    Avx2;
}

// the spelling a setting value has in @build[...] and files[...]
func describe[o: Opt] return[str] {
    match o {
        Opt.O0 => { return "O0"; },
        Opt.O1 => { return "O1"; },
        Opt.O2 => { return "O2"; },
    };
    return "";
}

func describe_debug[d: Debug] return[str] {
    match d {
        Debug.On => { return "On"; },
        Debug.Off => { return "Off"; },
    };
    return "";
}

func describe_bounds[b: Bounds] return[str] {
    match b {
        Bounds.Checked => { return "Checked"; },
        Bounds.Unchecked => { return "Unchecked"; },
    };
    return "";
}

func describe_contracts[c: Contracts] return[str] {
    match c {
        Contracts.On => { return "On"; },
        Contracts.Off => { return "Off"; },
    };
    return "";
}

func describe_simd[v: Simd] return[str] {
    match v {
        Simd.Base => { return "Base"; },
        Simd.Avx2 => { return "Avx2"; },
    };
    return "";
}
