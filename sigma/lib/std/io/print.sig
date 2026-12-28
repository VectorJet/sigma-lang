/*
 * std/io/print — formatted output of a slice of values (book 25.5.2):
 * println prints each element by its runtime type, then a newline. An `any`
 * is a type id and an address (book 5.3), so nothing is copied or allocated.
 * The element printers are the runtime's __sigma_out_* (runtime/sigma_rt.sigil).
 *
 * io::out[x] and io::print[a, b, ...] (the typed, zero-overhead path) are
 * lowered by the compiler and do not go through here.
 */

mode[functional];

use[std::io::writer];
use[std::io::format];

// formatted output: each value of the slice in order, then a newline
func println[args: noescape slice[any]] {
    // the whole line reaches stdout in one write (runtime coalescing)
    out_begin[];
    over[i = 0 until args.len] {
        print_any[args[i]];
    };
    out_str["\n".data, 1];
    out_flush[];
}

private @unsafe func any_id[v: noescape any] return[i64] {
    // `any` is a two-word aggregate { type_id, address }. Its parameter is
    // passed by address, so make the type-id word access explicit rather
    // than treating the aggregate pointer itself as ptr(i64).
    return deref[bitcast[addr[v] as rawptr, ptr[i64]]];
}

private @unsafe func any_at[v: noescape any] return[rawptr] {
    return deref[bitcast[bitcast[addr[v] as rawptr, i64] + 8, rawptr], rawptr];
}

// Write one `any` value to an arbitrary writer. Kept separate from the
// compiler-lowered io::out path so library code (notably eprint) can target
// stderr or any other writer without going through stdout's runtime helpers.
func write_any[w: writer::writer, v: noescape any] {
    @unsafe {
        expr id      = any_id[v];
        expr p       = any_at[v];
        expr a: i64  = 0;
        expr b: i32  = 0;
        expr c: u64  = 0;
        expr d: u32  = 0;
        expr e: u8   = 0;
        expr f: f64  = 0.0;
        expr g: bool = false;
        expr h: char = 'a';
        expr k: str  = "";
        expr m: cstr = "";
        if[id == any_id[a]] { format::write_i64[w, deref[p, i64]]; return; };
        if[id == any_id[b]] { format::write_i64[w, deref[p, i32] as i64]; return; };
        if[id == any_id[c]] { format::write_u64[w, deref[p, i64] as[truncate, u64]]; return; };
        if[id == any_id[d]] { format::write_u64[w, deref[p, u32] as u64]; return; };
        if[id == any_id[e]] { format::write_u64[w, deref[p, u8] as u64]; return; };
        if[id == any_id[f]] { format::write_f64[w, deref[p, f64], 6]; return; };
        if[id == any_id[g]] { format::write_bool[w, deref[p, bool]]; return; };
        if[id == any_id[h]] { format::write_char[w, deref[p, u32]]; return; };
        if[id == any_id[k]] {
            w.write_str[deref[p, str]];
            return;
        };
        if[id == any_id[m]] {
            write_cstr[w, deref[p, rawptr]];
            return;
        };
        w.write_str["<?>"];
    };
}

// A cstr has no length field; scan its terminator and write the resulting
// view. This is intentionally the same unsafe contract as printing a cstr.
private @unsafe func write_cstr[w: writer::writer, p: noescape rawptr] {
    mut n: i64 = 0;
    limit[deref[bitcast[bitcast[p, i64] + n, rawptr], u8] != 0] {
        set n += 1;
    };
    expr s = view[bitcast[p, ptr[u8]], n] as str;
    w.write_str[s];
}

// the runtime's printers (the ones io::out calls)
effect[io] func out_i64[v: i64] = @sigil {
    %v = arg v
    call void @__sigma_out_i64(i64 %v)
    ret void
};

effect[io] func out_u64[v: i64] = @sigil {
    %v = arg v
    call void @__sigma_out_u64(i64 %v)
    ret void
};

effect[io] func out_f64[v: f64] = @sigil {
    %v = arg v
    call void @__sigma_out_f64(f64 %v)
    ret void
};

effect[io] func out_bool[v: i64] = @sigil {
    %v = arg v
    call void @__sigma_out_bool(i64 %v)
    ret void
};

effect[io] func out_char[v: i64] = @sigil {
    %v = arg v
    call void @__sigma_out_char(i64 %v)
    ret void
};

effect[io] func out_cstr[v: noescape rawptr] = @sigil {
    %v = arg v
    call void @__sigma_out_cstr(ptr(u8) %v)
    ret void
};

effect[io] func out_str[p: noescape rawptr, n: i64] = @sigil {
    %p = arg p
    %n = arg n
    call void @__sigma_out_str(ptr(u8) %p, i64 %n)
    ret void
};

effect[io] func out_begin[] = @sigil {
    call void @__sigma_out_begin()
    ret void
};

effect[io] func out_flush[] = @sigil {
    call void @__sigma_out_flush()
    ret void
};

// one value of a println, by its type id (probe values give the ids)
func print_any[v: noescape any] {
    @unsafe {
        expr id      = any_id[v];
        expr p       = any_at[v];
        expr a: i64  = 0;
        expr b: i32  = 0;
        expr c: u64  = 0;
        expr d: u32  = 0;
        expr e: u8   = 0;
        expr f: f64  = 0.0;
        expr g: bool = false;
        expr h: char = 'a';
        expr k: str  = "";
        expr m: cstr = "";
        if[id == any_id[a]] { out_i64[deref[p, i64]]; return; };
        if[id == any_id[b]] { out_i64[deref[p, i32] as i64]; return; };
        if[id == any_id[c]] { out_u64[deref[p, i64]]; return; };
        if[id == any_id[d]] { out_u64[deref[p, u32] as i64]; return; };
        if[id == any_id[e]] { out_u64[deref[p, u8] as i64]; return; };
        if[id == any_id[f]] { out_f64[deref[p, f64]]; return; };
        if[id == any_id[g]] { out_bool[deref[p, u8] as i64]; return; };
        if[id == any_id[h]] { out_char[deref[p, u32] as i64]; return; };
        if[id == any_id[k]] {
            expr sv = deref[p, str];
            out_str[sv.data, sv.len as i64];
            return;
        };
        if[id == any_id[m]] { out_cstr[deref[p, rawptr]]; return; };
        out_str["<?>".data, 3];
    };
}
