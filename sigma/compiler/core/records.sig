/*
 * core/records — the compiler's shared records as stores.
 *
 * Symbols, types and enum variants are allocated as raw memory and passed
 * around as i64 handles. Code reads and writes their fields through these stores,
 * not through byte offsets: as_sym[s].ty in place of deref[bitcast[s +% STYPE, rawptr], i64].
 * The as_* views are the one place a handle becomes a typed pointer. The
 * layouts match the offsets in core/defs.sig (SYM_SIZE, TYPE_SIZE, VAR_SIZE),
 * which are what allocation still uses.
 */

// a named entity: a function, local, field, constant, type, module ... (SK_*)
use[T_RAWBLOCK from defs];
use[fe_alloc from rt];

store symbol {
    mut kind:       i64;              // SK_*
    mut name:       i64;              // its name: a pointer into the source
    mut len:        i64;              // the name's length
    mut ty:         ptr[type_record]; // its type
    mut decl:       i64;              // its declaration node
    mut flags:      i64;              // SF_*
    mut id:         i64;              // the codegen slot
    mut next:       ptr[symbol];      // the hash chain or scope chain
    mut value:      i64;              // a constant's value
    mut known:      i64;              // 1: value is known
    mut owner:      i64;              // the store owning an op or field
    mut aux:        i64;              // meaning depends on the kind
    mut module:     i64;              // the module (source id) that declares it
    mut hash_next:  ptr[symbol];      // a local's next symbol in its name-hash bucket
    mut depth:      i64;              // a local's depth in the scope stack (1 = outermost)
    mut sf_gen:     i64;              // the safety pass's function generation of sf_idx
    mut sf_idx:     i64;              // the binding's entry in that pass's table
    mut sf_dep_gen: i64;              // the safety pass's function generation of sf_deps
    mut sf_deps:    i64;              // cells [entry index, next] of the entries rooted here
    mut because:    i64;              // its provenance node (the type annotation or initializer)
}

// a type (TY_*): what a, b and c hold depends on the kind (core/defs.sig)
store type_record {
    mut kind:  i64; // TY_*
    mut a:     i64;
    mut b:     i64;
    mut c:     i64;
    mut bytes: i64; // its size in bytes
    mut align: i64;
    mut sigil: i64; // its sigIL spelling (C string)
    mut name:  i64; // its name (C string)
    mut tag:   i64; // TY_UNION: the tag's width in bytes (0 = one byte)
}

// a variant of an enum or error set
store variant {
    mut name:         i64; // 0: anonymous
    mut len:          i64; // the name's length
    mut payload:      i64; // its payload type (0 = tag only)
    mut next:         i64;
    mut discriminant: i64;
    mut ordinal:      i64; // a dense index for compiler bookkeeping, never an ABI tag
}

export func as_sym[h: i64] return[ptr[symbol]] {
    @unsafe {
        return bitcast[h, ptr[symbol]];
    };
}

export func as_ty[h: i64] return[ptr[type_record]] {
    @unsafe {
        return bitcast[h, ptr[type_record]];
    };
}

// a symbol pointer back to its i64 handle
export func sym_h[s: ptr[symbol]] return[i64] {
    @unsafe {
        return bitcast[s, i64];
    };
}

// the null symbol pointer: an empty chain, no symbol yet
export func sym_none[] return[ptr[symbol]] {
    return as_sym[0];
}

// 1: s points at a symbol (the end of a chain is a null pointer)
export func sym_some[s: ptr[symbol]] return[bool] {
    return sym_h[s] != 0;
}

// a type pointer back to the i64 handle the rest of the compiler passes around
export func ty_h[t: ptr[type_record]] return[i64] {
    @unsafe {
        return bitcast[t, i64];
    };
}

export func as_variant[h: i64] return[ptr[variant]] {
    @unsafe {
        return bitcast[h, ptr[variant]];
    };
}

/*
 * what a name in an @ast tree stands for in one instance (book 22.8): the
 * running generator's bindings, as the quote copier reads them
 */
store substitution {
    mut name:  i64; // the name the tree spells
    mut len:   i64; // its length
    mut kind:  i64; // SUB_*
    mut value: i64; // SUB_NAME, SUB_STR: the text; SUB_CODE: the node; SUB_VALUE: the value
    mut extra: i64; // SUB_NAME, SUB_STR: the text's length; SUB_CODE: its CODE_* category
}

export func as_subst[h: i64] return[ptr[substitution]] {
    @unsafe {
        return bitcast[h, ptr[substitution]];
    };
}

// an array of count substitutions (zeroed)
export func subst_new[count: i64] return[i64] {
    return fe_alloc[count *% sizeof[substitution] as i64];
}

// entry i of a substitution array
export func subst_at[sub: i64, i: i64] return[i64] {
    return sub +% i *% sizeof[substitution] as i64;
}

// a token of the lexer's stream (TOK_SIZE bytes)
/*
 * text and position both come from off: the token's byte offset in the text
 * of record rec (tok_rec_add; the line table is the lexer's, tok_pos). A
 * token whose text is not in a lexed text (cursor tok_text) has rec 0, and
 * off is its entry in the table of such texts (tok_synth_add).
 */
export store token {
    mut kind: i16; // T_* or KW_BASE + a keyword's id
    mut rec:  u16; // its text record, or 0
    mut len:  i32; // the text's length in bytes
    mut id:   i32; // an identifier's or keyword's symbol (lexer intern table), else 0
    mut off:  i32; // its byte offset in the text of rec; with rec 0, its synth entry
}

// the texts tokens are lexed from: their start address, by record index
mut G_tok_base: i64   = 0;
mut G_tok_nrec: i64   = 1; // index 0 is for synthesized texts
mut G_tok_caprec: i64 = 0;
// synthesized texts: (address, position) pairs
mut G_tok_syn: i64    = 0;
mut G_tok_nsyn: i64   = 0;
mut G_tok_capsyn: i64 = 0;

func grow_i64s[a: i64, n: i64, cap: i64] return[i64] {
    expr x = fe_alloc[cap *% 8];
    @unsafe {
        mut i: i64 = 0;
        limit[a != 0 && i < n][i +%= 1] {
            set deref[bitcast[x +% i *% 8, rawptr], i64] = deref[bitcast[a +% i *% 8, rawptr], i64];
        };
    };
    return x;
}

// a new text record for the text at data: its index (1 ..), or 0 when the
// table is full (65535 texts)
export func tok_rec_add[data: i64] return[i64] {
    if[G_tok_nrec > 65535] {
        return 0;
    };
    if[G_tok_nrec >= G_tok_caprec] {
        mut nc: i64 = 64;
        if[G_tok_caprec > 0] {
            set nc = G_tok_caprec *% 2;
        };
        set G_tok_base   = grow_i64s[G_tok_base, G_tok_nrec, nc];
        set G_tok_caprec = nc;
    };
    expr i = G_tok_nrec;
    @unsafe {
        set deref[bitcast[G_tok_base +% i *% 8, rawptr], i64] = data;
    };
    set G_tok_nrec += 1;
    return i;
}

// the start of the text of record i
export func tok_rec_base[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_tok_base +% i *% 8, rawptr], i64];
    };
}

// a synthesized text at p, for a token at position pos: its entry
export func tok_synth_add[p: i64, pos: i64] return[i64] {
    if[G_tok_nsyn *% 2 +% 2 > G_tok_capsyn] {
        mut nc: i64 = 256;
        if[G_tok_capsyn > 0] {
            set nc = G_tok_capsyn *% 2;
        };
        set G_tok_syn    = grow_i64s[G_tok_syn, G_tok_nsyn *% 2, nc];
        set G_tok_capsyn = nc;
    };
    expr i = G_tok_nsyn;
    @unsafe {
        set deref[bitcast[G_tok_syn +% i *% 16, rawptr], i64]      = p;
        set deref[bitcast[G_tok_syn +% i *% 16 +% 8, rawptr], i64] = pos;
    };
    set G_tok_nsyn += 1;
    return i;
}

// the position (line << 24 | column) of synthesized entry i
export func tok_synth_pos[i: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_tok_syn +% i *% 16 +% 8, rawptr], i64];
    };
}

// the source text of the token at t (a raw block's starts after its opener)
export func tok_txt[t: i64] return[i64] {
    @unsafe {
        expr tk = bitcast[t, ptr[token]];
        expr r  = tk.rec as i64;
        expr o  = tk.off as i64;
        if[r == 0] {
            return deref[bitcast[G_tok_syn +% o *% 16, rawptr], i64];
        };
        expr b = deref[bitcast[G_tok_base +% r *% 8, rawptr], i64] +% o;
        if[tk.kind as i64 == T_RAWBLOCK] {
            return b +% 1; // off is the opener's
        };
        return b;
    };
}

export func as_tok[t: i64] return[ptr[token]] {
    @unsafe {
        return bitcast[t, ptr[token]];
    };
}
