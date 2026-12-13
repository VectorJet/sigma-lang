/*
 * sigil/srcpos — Sigma source positions inside sigIL (book 29.3.1).
 *
 * A frontend declares its source files once at the top level and then marks
 * the statements of a function body with the position they came from:
 *
 *     file 1 "src/main.sig"
 *     pub func i64 @main() {
 *     @entry:
 *         loc 1 12 5
 *         %t1 = copy i64 0
 *
 * A `loc` holds until the next one or the end of the function. sigil's C
 * parser reads the tokens and calls in here; this module owns the file table,
 * checks the directives, and answers "where in the Sigma source is this"
 * for reports (C086, C0xx, S0xx, E035) and for -g line info.
 *
 * It is the first part of sigil written in Sigma. It is built freestanding
 * (no runtime, no allocation: the tables are fixed arrays) and linked into
 * build/sigil, which is first built once with srcpos_stub.c (stage 0,
 * directives read and ignored), because sigc needs a sigil to exist.
 */

const MAXFILE: i64 = 4096;  // file ids are 1 .. MAXFILE - 1
const ARENA: i64   = 65536; // bytes for every path, NUL-terminated

// srcpos_file results
const SP_OK: i64         = 0;
const SP_BAD_ID: i64     = 1; // id outside 1 .. MAXFILE - 1
const SP_REDECLARED: i64 = 2; // id already names another path
const SP_BAD_PATH: i64   = 3; // not a quoted, non-empty string
const SP_FULL: i64       = 4; // the path arena is full
const SP_BAD_ESCAPE: i64 = 5; // an escape other than \\ and \"

// srcpos_loc results
const SP_NO_FILE: i64  = 1; // the id was never declared with `file`
const SP_BAD_LINE: i64 = 2; // line < 1 or column < 0

mut G_off: array[i64, 4096]; // file id -> 1 + arena offset; 0 = undeclared
mut G_arena: array[u8, 65536];
mut G_used: i64 = 0;

// [0] = the current position (the last `loc`), [1] = the function's first
mut G_file: array[i64, 2];
mut G_line: array[i64, 2];
mut G_col: array[i64, 2];

// a new input: forget its files and positions
export func srcpos_reset[] {
    mut i: i64 = 0;
    limit[i < MAXFILE][i += 1] {
        set G_off[i] = 0;
    };
    set G_used = 0;
    srcpos_fn_begin[];
}

// a new function: positions do not carry over from the one before
export func srcpos_fn_begin[] {
    set G_file[0] = 0;
    set G_line[0] = 0;
    set G_col[0]  = 0;
    set G_file[1] = 0;
    set G_line[1] = 0;
    set G_col[1]  = 0;
}

// the byte at C address p + i
func byte_at[p: i64, i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[p +% i, rawptr], u8] as i64;
    };
}

// does the path stored at arena offset `off` equal the decoded text at G_used?
func same_path[off: i64, n: i64] return[i64] {
    mut i: i64 = 0;
    limit[i <= n][i += 1] {
        if[G_arena[off + i] != G_arena[G_used + i]] {
            return 0;
        };
    };
    return 1;
}

// `file <id> "<path>"`: text is the C string of the string token, quotes
// included, as sigil's lexer keeps it
export func srcpos_file[id: i64, text: i64] return[i64] {
    if[id < 1 || id >= MAXFILE] {
        return SP_BAD_ID;
    };
    if[text == 0 || byte_at[text, 0] != 34] {
        return SP_BAD_PATH;
    };
    // decode into the free end of the arena; keep it only if it is new
    mut i: i64 = 1;
    mut n: i64 = 0;
    limit[byte_at[text, i] != 34][i += 1] {
        mut c: i64 = byte_at[text, i];
        if[c == 0] {
            return SP_BAD_PATH;
        };
        if[c == 92] {
            set i += 1;
            set c = byte_at[text, i];
            if[c != 92 && c != 34] {
                return SP_BAD_ESCAPE;
            };
        };
        if[G_used + n + 1 >= ARENA] {
            return SP_FULL;
        };
        set G_arena[G_used + n] = c as u8;
        set n += 1;
    };
    if[n == 0] {
        return SP_BAD_PATH;
    };
    set G_arena[G_used + n] = 0;
    if[G_off[id] != 0] {
        // declaring the same file twice is harmless; renaming it is not
        if[same_path[G_off[id] - 1, n] == 1] {
            return SP_OK;
        };
        return SP_REDECLARED;
    };
    set G_off[id] = G_used + 1;
    set G_used += n + 1;
    return SP_OK;
}

// `loc <id> <line> <col>`: the statements from here on came from there
export func srcpos_loc[id: i64, line: i64, col: i64] return[i64] {
    if[id < 1 || id >= MAXFILE] {
        return SP_NO_FILE;
    };
    if[G_off[id] == 0] {
        return SP_NO_FILE;
    };
    if[line < 1 || col < 0] {
        return SP_BAD_LINE;
    };
    set G_file[0] = id;
    set G_line[0] = line;
    set G_col[0]  = col;
    if[G_file[1] == 0] {
        set G_file[1] = id;
        set G_line[1] = line;
        set G_col[1]  = col;
    };
    return SP_OK;
}

/*
 * which: 0 = the current statement, 1 = the function's first statement.
 * A report made while a function is parsed points at the statement being
 * read; one made later, by an optimization or the emitter, only knows the
 * function, and points at where it starts.
 */
func pick[which: i64] return[i64] {
    if[which == 0] {
        return 0;
    };
    return 1;
}

export func srcpos_file_id[which: i64] return[i64] {
    return G_file[pick[which]];
}

// the C address of file id's path, or 0 when it is not declared
export func srcpos_file_path[id: i64] return[i64] {
    if[id < 1 || id >= MAXFILE] {
        return 0;
    };
    if[G_off[id] == 0] {
        return 0;
    };
    @unsafe {
        return bitcast[addr[G_arena[G_off[id] - 1]], i64];
    };
}

// the C address of the path, or 0 when no `loc` applies
export func srcpos_path[which: i64] return[i64] {
    return srcpos_file_path[G_file[pick[which]]];
}

export func srcpos_line[which: i64] return[i64] {
    return G_line[pick[which]];
}

export func srcpos_col[which: i64] return[i64] {
    return G_col[pick[which]];
}
