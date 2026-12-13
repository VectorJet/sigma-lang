/*
 * std/process/env — environment variables (libsig process), after musl's
 * getenv and the environ array. The environment is the NULL-terminated array of
 * "NAME=VALUE" strings that follows argv in the process's startup memory
 * (envp = argv + (argc + 1) * 8), so it is available as soon as main starts
 * and, like the arguments, is never copied. Read-only: setenv would need a
 * copy of the whole block, and nothing here yet wants one.
 *
 *   expr home = env::get["HOME"];       // "" when unset (has tells the difference)
 *   limit[i < env::count[]][i += 1] { ... env::entry[i] ... };
 */

mode[functional];

use[std::core::strings];
use[std::process::args];

// the address of environ[0]
private @unsafe func environ_addr[] return[i64] {
    if[args::argv_addr[] == 0] {
        return 0;
    };
    return args::argv_addr[] + (args::count[] + 1) * 8;
}

// the address of environ[0] (the envp a child process inherits), 0 before main
func block_addr[] return[i64] {
    @unsafe {
        return environ_addr[];
    };
}

// how many variables
func count[] return[i64] {
    @unsafe {
        expr base_at = environ_addr[];
        if[base_at == 0] {
            return 0;
        };
        mut n: i64 = 0;
        limit[deref[bitcast[base_at + n * 8, rawptr], i64] != 0][n += 1] {};
        return n;
    };
}

// variable i as "NAME=VALUE"; "" when out of range
func entry[i: i64] return[str] {
    @unsafe {
        if[i < 0 || i >= count[]] {
            return "";
        };
        return args::cstr_view[deref[bitcast[environ_addr[] + i * 8, rawptr], i64]];
    };
}

// the index of the variable called name, or -1
func index_of[name: str] return[i64] {
    mut i: i64 = 0;
    expr n     = count[];
    limit[i < n][i += 1] {
        expr e = entry[i];
        if[e.len > name.len && e[name.len] == 61 && strings::starts_with[e, name]] {
            return i;
        };
    };
    return 0 - 1;
}

func has[name: str] return[bool] {
    return index_of[name] >= 0;
}

// the value of name; "" when it is unset (or set to nothing)
func get[name: str] return[str] {
    expr i = index_of[name];
    if[i < 0] {
        return "";
    };
    expr e = entry[i];
    return e[((name.len + 1) as u64) until e.len];
}
