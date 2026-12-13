/*
 * zork/sources — the source registry (book 23.17).
 *
 * Every file a tool reports against is registered once and named by an id
 * afterwards. The compiler registers the main file (id 0) and every spliced
 * module; sigld will register its input objects and archives (text 0, len 0:
 * the renderer then prints a path-only `--> file` line, no snippet).
 *
 * A module interface (.sigi) is registered with the module's source file as
 * its path and the interface as its text, but marked iface: its positions are
 * canonical lines, not lines of that file, so the renderer names the interface
 * and shows neither a line nor a snippet from it.
 */

use[
    buf_byte,
    buf_cstr,
    buf_cstr_copy,
    buf_new,
    cstr_addr,
    cstr_at,
    cstr_len,
    fe_alloc,
    fe_getcwd,
    fe_grow,
    mem_eq,
    from rt
];

const SRC_CAP_INITIAL: i64 = 64;

mut G_src_path: i64  = 0; // source id -> C-string path
mut G_src_data: i64  = 0; // source id -> source text (or 0)
mut G_src_len: i64   = 0; // source id -> text length
mut G_src_iface: i64 = 0; // source id -> interface flag
mut G_src_name: i64  = 0; // source id -> canonical interface name
mut G_src_cap: i64   = 0;
mut G_nsrc: i64      = 0;
mut G_cwd: i64       = 0; // the working directory with a trailing '/', or 0

func zork_sources_ensure_cap[need: i64] {
    if[G_src_cap == 0] {
        set G_src_cap   = SRC_CAP_INITIAL;
        set G_src_path  = fe_alloc[G_src_cap *% 8];
        set G_src_data  = fe_alloc[G_src_cap *% 8];
        set G_src_len   = fe_alloc[G_src_cap *% 8];
        set G_src_iface = fe_alloc[G_src_cap *% 8];
        set G_src_name  = fe_alloc[G_src_cap *% 8];
    };
    limit[G_src_cap < need] {
        expr old_bytes  = G_src_cap *% 8;
        set G_src_path  = fe_grow[G_src_path, old_bytes];
        set G_src_data  = fe_grow[G_src_data, old_bytes];
        set G_src_len   = fe_grow[G_src_len, old_bytes];
        set G_src_iface = fe_grow[G_src_iface, old_bytes];
        set G_src_name  = fe_grow[G_src_name, old_bytes];
        set G_src_cap   = G_src_cap *% 2;
    };
}

export func zork_sources_init[] {
    set G_src_cap = 0;
    zork_sources_ensure_cap[1];
    set G_nsrc     = 0;
    expr cwd: cstr = cstr_at[fe_getcwd[]];
    set G_cwd      = 0;
    if[cstr_len[cwd] > 1] {
        expr b = buf_new[cstr_len[cwd] +% 2];
        buf_cstr[b, cwd];
        buf_byte[b, 47];
        set G_cwd = buf_cstr_copy[b];
    };
}

// the working directory with a trailing '/' (0 when unknown): paths under it
// are shown relative to it
export func zork_cwd[] return[i64] {
    return G_cwd;
}

// a path as people should read it: relative when it is under the working
// directory
export func zork_shown_path[path: i64] return[cstr] {
    if[path == 0 || G_cwd == 0] {
        return cstr_at[path];
    };
    expr n = cstr_len[cstr_at[G_cwd]];
    if[cstr_len[cstr_at[path]] > n && mem_eq[path, n, cstr_at[G_cwd], n] == 1] {
        return cstr_at[path +% n];
    };
    return cstr_at[path];
}

// zork_add_source(path, data, len) -> source id
export func zork_add_source[path_text: cstr, data: i64, n: i64] return[i64] {
    expr path = cstr_addr[path_text];
    @unsafe {
        expr id = G_nsrc;
        zork_sources_ensure_cap[id +% 1];
        set deref[bitcast[G_src_path +% id *% 8, rawptr], i64]  = path;
        set deref[bitcast[G_src_data +% id *% 8, rawptr], i64]  = data;
        set deref[bitcast[G_src_len +% id *% 8, rawptr], i64]   = n;
        set deref[bitcast[G_src_iface +% id *% 8, rawptr], i64] = 0;
        set deref[bitcast[G_src_name +% id *% 8, rawptr], i64]  = 0;
        set G_nsrc                                              = id +% 1;
        return id;
    };
}

// zork_add_interface(path, data, len, name) -> id: a module interface whose
// path is the module's source file and name its canonical module name
// (std.alloc.allocator). The text is the interface, not the source file.
export func zork_add_interface[path: i64, data: i64, n: i64, name: i64] return[i64] {
    expr id = zork_add_source[cstr_at[path], data, n];
    @unsafe {
        set deref[bitcast[G_src_iface +% id *% 8, rawptr], i64] = 1;
        set deref[bitcast[G_src_name +% id *% 8, rawptr], i64]  = name;
    };
    return id;
}

// is id a registered source?
export func zork_source_valid[id: i64] return[i64] {
    if[id < 0 || id >= G_nsrc] {
        return 0;
    };
    return 1;
}

export func zork_source_text[id: i64] return[i64] {
    @unsafe {
        if[zork_source_valid[id] == 0] {
            return 0;
        };
        return deref[bitcast[G_src_data +% id *% 8, rawptr], i64];
    };
}

export func zork_source_len[id: i64] return[i64] {
    @unsafe {
        if[zork_source_valid[id] == 0] {
            return 0;
        };
        return deref[bitcast[G_src_len +% id *% 8, rawptr], i64];
    };
}

export func zork_source_path[id: i64] return[i64] {
    @unsafe {
        if[zork_source_valid[id] == 0] {
            return 0;
        };
        return deref[bitcast[G_src_path +% id *% 8, rawptr], i64];
    };
}

// is this source a module interface?
export func zork_source_iface[id: i64] return[i64] {
    @unsafe {
        if[zork_source_valid[id] == 0] {
            return 0;
        };
        return deref[bitcast[G_src_iface +% id *% 8, rawptr], i64];
    };
}

// an interface's canonical module name, or 0
export func zork_source_name[id: i64] return[i64] {
    @unsafe {
        if[zork_source_valid[id] == 0] {
            return 0;
        };
        return deref[bitcast[G_src_name +% id *% 8, rawptr], i64];
    };
}
