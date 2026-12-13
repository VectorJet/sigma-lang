/*
 * infrastructure/context/inject — injecting nodes into the active tree, with
 * provenance.
 *
 * Metaprogramming in Sigma never produces text: a generator, a comptime block
 * or derive builds N_* nodes and links them into the tree, and the checker runs
 * over them where they land. Every injected node carries a provenance record
 * (NPROV, layout in core/defs.sig): who asked for it, in which phase, at which
 * site, and the provenance of that site, so a generator called from generated
 * code has a chain back to source. The record lives on the node in the arena;
 * nothing here keeps state of its own.
 *
 * A report at an injected node (sem_err) adds the chain as its note:
 *
 *   = note: injected by generator 'getter' at app.sig:12:5 (semantic phase)
 *
 *   records    ctx_provenance ctx_prov_who ctx_prov_phase ctx_prov_src
 *              ctx_prov_pos ctx_prov_parent
 *   injecting  ctx_node ctx_stamp ctx_inject_after
 *   asking     ctx_node_provenance ctx_provenance_text
 */

// ── records ─────────────────────────────────────────────────────────────

// a provenance record: who (C string) injects at node site in phase. The
// site's own provenance (or, for a site with none, that of the function it
// is in) becomes the parent, so nested injections chain.
use[PROV_PARENT, PROV_PHASE, PROV_POS, PROV_SIZE, PROV_SRC, PROV_WHO from defs];
use[buf_cstr, buf_cstr_copy, buf_int, buf_new, cstr_addr, cstr_at, fe_alloc from rt];
use[node_next, node_pos, node_prov, node_set_next, node_set_prov, node_src from node];
use[zork_shown_path, zork_source_path from sigma::zork::sources];
use[zork_phase_name from sigma::zork::zork];
use[gget_G_fn from sigma::compiler::core::hooks];

export func ctx_provenance[who_text: cstr, site: i64, phase: i64] return[i64] {
    expr who = cstr_addr[who_text];
    @unsafe {
        expr r                                           = fe_alloc[PROV_SIZE];
        set deref[bitcast[r +% PROV_WHO, rawptr], i64]   = who;
        set deref[bitcast[r +% PROV_PHASE, rawptr], i64] = phase;
        if[site != 0] {
            set deref[bitcast[r +% PROV_SRC, rawptr], i64]    = node_src[site];
            set deref[bitcast[r +% PROV_POS, rawptr], i64]    = node_pos[site];
            set deref[bitcast[r +% PROV_PARENT, rawptr], i64] = ctx_node_provenance[site];
        };
        return r;
    };
}

export func ctx_prov_who[r: i64] return[cstr] {
    @unsafe {
        return cstr_at[deref[bitcast[r +% PROV_WHO, rawptr], i64]];
    };
}

export func ctx_prov_phase[r: i64] return[i64] {
    @unsafe {
        return deref[bitcast[r +% PROV_PHASE, rawptr], i64];
    };
}

export func ctx_prov_src[r: i64] return[i64] {
    @unsafe {
        return deref[bitcast[r +% PROV_SRC, rawptr], i64];
    };
}

export func ctx_prov_pos[r: i64] return[i64] {
    @unsafe {
        return deref[bitcast[r +% PROV_POS, rawptr], i64];
    };
}

export func ctx_prov_parent[r: i64] return[i64] {
    @unsafe {
        return deref[bitcast[r +% PROV_PARENT, rawptr], i64];
    };
}

// ── injecting ───────────────────────────────────────────────────────────

// mark node n as injected under r
export func ctx_stamp[n: i64, r: i64] {
    if[n != 0] {
        node_set_prov[n, r];
    };
}

// link the list items after node at, each stamped with r; returns the last
export func ctx_inject_after[at: i64, items: i64, r: i64] return[i64] {
    mut last: i64 = items;
    ctx_stamp[last, r];
    limit[node_next[last] != 0] {
        set last = node_next[last];
        ctx_stamp[last, r];
    };
    node_set_next[last, node_next[at]];
    node_set_next[at, items];
    return last;
}

// ── asking ──────────────────────────────────────────────────────────────

// where n came from: its own record, else the record of the function being
// checked (a node inside an injected declaration), else 0 (source code)
export func ctx_node_provenance[n: i64] return[i64] {
    if[n != 0 && node_prov[n] != 0] {
        return node_prov[n];
    };
    expr fn = gget_G_fn[];
    if[fn != 0 && fn != n] {
        return node_prov[fn];
    };
    return 0;
}

func prov_site[b: i64, r: i64] {
    buf_cstr[b, ctx_prov_who[r]];
    expr path = zork_shown_path[zork_source_path[ctx_prov_src[r]]];
    expr pos  = ctx_prov_pos[r];
    if[cstr_addr[path] != 0 && pos != 0] {
        buf_cstr[b, " at "];
        buf_cstr[b, path];
        buf_cstr[b, ":"];
        buf_int[b, pos >> 24];
        buf_cstr[b, ":"];
        buf_int[b, pos & 16777215];
    };
}

// "injected by <who> at <file:line:col> (<phase> phase), via <who> at ..."
export func ctx_provenance_text[r: i64] return[i64] {
    if[r == 0] {
        return 0;
    };
    expr b = buf_new[128];
    buf_cstr[b, "injected by "];
    prov_site[b, r];
    buf_cstr[b, " ("];
    buf_cstr[b, cstr_at[zork_phase_name[ctx_prov_phase[r]]]];
    buf_cstr[b, " phase)"];
    mut p: i64     = ctx_prov_parent[r];
    mut depth: i64 = 0;
    limit[p != 0 && depth < 8][depth += 1] {
        buf_cstr[b, ", via "];
        prov_site[b, p];
        set p = ctx_prov_parent[p];
    };
    return buf_cstr_copy[b];
}
