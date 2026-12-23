/*
 * std/process/args — the command-line arguments (libsig process), after Rust's
 * std::env::args and musl's __libc_start_main argv handling.
 *
 * The generated `main` (with or without parameters, and the hooks entry
 * wrapper) records argc and argv in the runtime before anything else runs
 * (__sigma_args_set in runtime/sigma_rt.sigil), so any code can ask for the
 * arguments without main passing them down:
 *
 *   expr n = args::count[];                 // including the program name
 *   expr prog = args::program[];            // argument 0
 *   expr first = args::get[1];              // "" when there is none
 *
 * The strings are views of the process's original argument memory, valid for
 * the life of the program. Nothing is copied or allocated.
 */

mode[functional];

effect[env] func argc_raw[] return[i64] = @sigil {
    %r = call i64 @__sigma_argc()
    ret i64 %r
};

// the address of argv[0]'s slot (an array of char*, ending in NULL), 0 before main
effect[env] func argv_raw[] return[i64] = @sigil {
    %p = call ptr(ptr(u8)) @__sigma_argv()
    %i = bitcast ptr(ptr(u8)) %p to i64
    ret i64 %i
};

// how many arguments, the program name included
func count[] return[i64] {
    return argc_raw[];
}

// the address of argv (for code that walks it itself, or hands it on)
func argv_addr[] return[i64] {
    return argv_raw[];
}

// the length of the NUL-terminated string at at
// unsafe: integer address parameter 'at' has no typed provenance
internal @unsafe func cstr_len[at: i64] return[i64] {
    mut n: i64 = 0;
    limit[deref[bitcast[at + n, rawptr], u8] != 0][n += 1] {};
    return n;
}

// the string at the address (a view; "" for 0)
// unsafe: integer address parameter 'at' has no typed provenance
internal @unsafe func cstr_view[at: i64] return[str] {
    if[at == 0] {
        return "";
    };
    return view[bitcast[at, ptr[u8]], cstr_len[at]] as str;
}

// argument i (0 is the program name); "" when i is out of range
func get[i: i64] return[str] {
    @unsafe {
        if[i < 0 || i >= count[] || argv_raw[] == 0] {
            return "";
        };
        return cstr_view[deref[bitcast[argv_raw[] + i * 8, rawptr], i64]];
    };
}

// the program name as it was invoked
func program[] return[str] {
    return get[0];
}

// strings::equal, by hand: sigc itself imports this module, and the frozen
// compiler that bootstraps sigc cannot read what std::core::strings imports
private func same[a: str, b: str] return[bool] {
    if[a.len != b.len] {
        return false;
    };
    over[i = 0 until a.len] {
        if[a[i] != b[i]] {
            return false;
        };
    };
    return true;
}

// is there an argument exactly equal to s (after the program name)?
func has[s: str] return[bool] {
    mut i: i64 = 1;
    limit[i < count[]][i += 1] {
        if[same[get[i], s]] {
            return true;
        };
    };
    return false;
}

// the index of the first argument equal to s at or after `from_index`, or -1
func find[s: str, from_index: i64] return[i64] {
    mut i = from_index;
    if[i < 1] {
        set i = 1;
    };
    limit[i < count[]][i += 1] {
        if[same[get[i], s]] {
            return i;
        };
    };
    return 0 - 1;
}
