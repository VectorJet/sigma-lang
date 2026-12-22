/*
 * features/use/parse — parsing of the `use` declaration (book 18.5, 26.4.3).
 *
 *   use[a::b::c]                       a module
 *   use[a::b as alias]                 renamed namespace
 *   use[a::{b, c::{d, e as name}}]      nested module path group
 *   use[item as local, other from a::b] selected names with independent aliases
 *   use[client with net, alloc]        the effects granted to it (book 18.5.8)
 *   use[c::stdio]  use "x.h"           a C header, imported like a module
 *
 * Produces an N_USE node (features/use/ast.sig). The parser dispatches here
 * on KW_USE; parsing helpers (expect, accept, node_at ...) are the shared
 * parser infrastructure.
 */

// use[a::b::c] / use[path as alias] / use[item, item from path as alias];
// a module path is separated by '::' only (book 18.5.1)
use[
    KW_BASE,
    KW_LAST,
    T_COMMA,
    T_DCOLON,
    T_DOT,
    T_IDENT,
    T_LBRACE,
    T_LBRACK,
    T_RBRACE,
    T_RBRACK,
    T_SEMI,
    T_STAR,
    T_STR,
    from defs
];
use[F_LOCAL_USE from defs];
use[KW_AS, N_IDENT, N_USE, W_FROM, W_WITH from syntax];
use[buf_byte, buf_cstr_copy, buf_len, buf_new, byte_at, cstr_at, fe_alloc, fe_cstr_of, range_is from rt];
use[node_clone, node_flags, node_next, node_set_flags, node_set_next from node];
use[as_tok, tok_txt from records];
use[is_ident_char from sigma::compiler::infrastructure::lexer::scanner];
use[
    accept,
    advance,
    at_id,
    cur_kind,
    cur_tok,
    expect,
    expect_ident,
    inside,
    list_append,
    list_first,
    node_at,
    node_text,
    parse_error,
    peek_id,
    peek_kind,
    sync_stmt,
    from sigma::compiler::infrastructure::parser::cursor
];
use[
    use_mark_header,
    use_path,
    use_set_alias,
    use_set_grant,
    use_set_header,
    use_set_item_alias,
    use_set_items,
    use_set_module,
    use_set_path,
    from sigma::compiler::features::use::ast
];
use[effect_name_list from sigma::compiler::features::effects::parse];
use[ident_set_name, ident_set_name_len from sigma::compiler::features::expressions::ast];

/*
 * Reserved words remain illegal as declarations and aliases, but a module
 * directory may legitimately be named `use`, `match`, `comptime`, etc.
 * Accept keyword tokens only in path position and preserve their source text
 * in the path AST.
 */
func use_path_segment[what_text: cstr] return[i64] {
    expr k = cur_kind[];
    if[k == T_IDENT] {
        return expect_ident[what_text];
    };
    if[k >= KW_BASE && k <= KW_LAST] {
        return advance[];
    };
    return expect_ident[what_text];
}

export func parse_use_path[path: i64] return[i64] {
    limit {
        expr nm = use_path_segment["a module path"];
        if[nm == 0] {
            return 0;
        };
        list_append[path, node_text[N_IDENT, nm]];
        if[cur_kind[] == T_DOT] {
            parse_error["module paths are separated by '::', not '.' (write a::b)"];
            advance[];
        } elif[accept[T_DCOLON] == 0] {
            return 1;
        };
    };
    return 1;
}

// A path group expands to a list of ordinary N_USE nodes. Keeping the
// expansion here lets every later compiler phase continue to process one
// import per node. The parent use node supplies source position/provenance.
mut G_use_group_head: i64  = 0;
mut G_use_group_tail: i64  = 0;
mut G_use_was_grouped: i64 = 0;

func use_group_join[prefix: i64, suffix: i64] return[i64] {
    expr head  = fe_alloc[8];
    mut p: i64 = prefix;
    limit[p != 0] {
        expr cp = node_clone[p];
        node_set_next[cp, 0];
        list_append[head, cp];
        set p = node_next[p];
    };
    set p = suffix;
    limit[p != 0] {
        expr cp = node_clone[p];
        node_set_next[cp, 0];
        list_append[head, cp];
        set p = node_next[p];
    };
    return list_first[head];
}

func use_group_emit[parent: i64, path: i64, alias: i64] {
    mut u: i64 = parent;
    if[G_use_group_head != 0] {
        set u = node_clone[parent];
    };
    use_set_path[u, path];
    use_set_alias[u, alias];
    use_set_items[u, 0];
    use_set_module[u, 0];
    use_set_header[u, 0];
    node_set_flags[u, 0];
    node_set_next[u, 0];
    if[G_use_group_head == 0] {
        set G_use_group_head = u;
    } else {
        node_set_next[G_use_group_tail, u];
    };
    set G_use_group_tail = u;
}

// Parse a group entry relative to prefix. `core::{a, b}` recurses with
// prefix+core; a leaf such as `core::strings as text` emits one N_USE node.
func parse_use_group_entry[parent: i64, prefix: i64] {
    expr suffix_head = fe_alloc[8];
    mut nested: i64  = 0;
    limit {
        expr seg = use_path_segment["a module path inside the group"];
        if[seg == 0] {
            sync_stmt[];
            return;
        };
        list_append[suffix_head, node_text[N_IDENT, seg]];
        if[accept[T_DCOLON] == 1] {
            if[accept[T_LBRACE] == 1] {
                set nested = use_group_join[prefix, list_first[suffix_head]];
                parse_use_group_contents[parent, nested];
                return;
            };
            continue;
        };
        break;
    };
    mut alias: i64 = 0;
    if[accept[KW_AS] == 1] {
        expr al = expect_ident["a module alias"];
        if[al != 0] {
            set alias = node_text[N_IDENT, al];
        };
    };
    expr full = use_group_join[prefix, list_first[suffix_head]];
    use_group_emit[parent, full, alias];
}

func parse_use_group_contents[parent: i64, prefix: i64] {
    if[cur_kind[] == T_RBRACE] {
        parse_error["a module path group cannot be empty"];
        advance[];
        return;
    };
    limit[inside[T_RBRACE] == 1] {
        parse_use_group_entry[parent, prefix];
        if[accept[T_COMMA] == 0] {
            break;
        };
        if[cur_kind[] == T_RBRACE] {
            break;
        };
    };
    expect[T_RBRACE, "'}' after module path group"];
}

// Parse a module path which may end in `::{...}`. Returns the original node
// for a plain path, or the expanded N_USE sibling chain for a group.
func parse_use_namespace[parent: i64] return[i64] {
    set G_use_was_grouped = 0;
    expr prefix_head      = fe_alloc[8];
    mut grouped: i64      = 0;
    limit {
        expr seg = use_path_segment["a module path"];
        if[seg == 0] {
            return parent;
        };
        list_append[prefix_head, node_text[N_IDENT, seg]];
        if[cur_kind[] == T_DOT] {
            parse_error["module paths are separated by '::', not '.' (write a::b)"];
            advance[];
        };
        if[accept[T_DCOLON] == 1] {
            if[accept[T_LBRACE] == 1] {
                set grouped           = 1;
                set G_use_was_grouped = 1;
                set G_use_group_head  = 0;
                set G_use_group_tail  = 0;
                parse_use_group_contents[parent, list_first[prefix_head]];
                break;
            };
            continue;
        };
        break;
    };
    if[grouped == 1] {
        return G_use_group_head;
    };
    use_set_path[parent, list_first[prefix_head]];
    return parent;
}

export func parse_use[] return[i64] {
    @unsafe {
        if[(peek_kind[1] == T_IDENT && peek_kind[2] == T_STR) || peek_kind[1] == T_STR] {
            return parse_use_header[];
        };
        expr kt = advance[];
        expr n  = node_at[N_USE, kt];
        if[expect[T_LBRACK, "'['"] == 0] {
            sync_stmt[];
            return n;
        };
        expr path = fe_alloc[8];
        // An identifier followed by ',', 'from', or `as alias` followed by
        // ',' / 'from' starts a selected-item list; otherwise it is a module.
        expr glob = cur_kind[] == T_STAR && peek_id[1, W_FROM] == 1;
        expr selected = glob || cur_kind[] == T_IDENT && (
            peek_kind[1] == T_COMMA || peek_id[1, W_FROM] == 1
            || (peek_kind[1] == KW_AS && (peek_kind[3] == T_COMMA || peek_id[3, W_FROM] == 1))
        );
        if[!selected] {
            // Namespace imports may end in a nested `::{...}` path group.
            expr expanded = parse_use_namespace[n];
            if[expanded == n && use_path[n] == 0] {
                sync_stmt[];
                return n;
            };
            if[G_use_was_grouped == 0 && expanded == n && accept[KW_AS] == 1] {
                expr al = expect_ident["an alias"];
                if[al != 0] {
                    use_set_alias[n, node_text[N_IDENT, al]];
                };
            } elif[G_use_was_grouped == 1 && accept[KW_AS] == 1] {
                parse_error["alias each module inside a path group instead of aliasing the group"];
                expect_ident["a module alias"];
            };
            parse_use_grant[expanded];
            expect[T_RBRACK, "']'"];
            accept[T_SEMI];
            return expanded;
        };
        mut nitems: i64 = 0;
        if[glob] {
            // use[* from Color]: every variant of an enum (book 18.5.7)
            list_append[path, node_text[N_IDENT, advance[]]];
            set nitems = 2;
        };
        limit[!glob] {
            expr it = expect_ident["an imported name"];
            if[it == 0] {
                sync_stmt[];
                return n;
            };
            expr item = node_text[N_IDENT, it];
            if[accept[KW_AS] == 1] {
                expr item_alias = expect_ident["an imported-name alias"];
                if[item_alias != 0] {
                    use_set_item_alias[item, node_text[N_IDENT, item_alias]];
                };
            };
            list_append[path, item];
            set nitems = nitems +% 1;
            if[accept[T_COMMA] == 0] {
                break;
            };
            // a trailing comma: use[a, b, from path] (sigc fmt's split form)
            if[at_id[W_FROM] == 1] {
                break;
            };
        };
        if[at_id[W_FROM] != 1] {
            parse_error["expected 'from'"];
            sync_stmt[];
            return n;
        };
        advance[];
        use_set_items[n, list_first[path]];
        set deref[bitcast[path, rawptr], i64] = 0;
        if[parse_use_path[path] == 0] {
            sync_stmt[];
            return n;
        };
        if[cur_kind[] == KW_AS && glob] {
            parse_error["a glob use cannot be renamed; alias single variants instead"];
        } elif[cur_kind[] == KW_AS && nitems > 1] {
            parse_error["'as' renames one imported name; write one use per alias"];
        };
        if[accept[KW_AS] == 1] {
            expr al = expect_ident["an alias"];
            if[al != 0] {
                use_set_alias[n, node_text[N_IDENT, al]];
            };
        };
        use_set_path[n, list_first[path]];
        parse_use_grant[n];
        expect[T_RBRACK, "']'"];
        accept[T_SEMI];
        return n;
    };
}

// with a, m::b / with none: the effects the imported module may have (book
// 18.5.8), on every use of a path group
func parse_use_grant[first: i64] {
    if[at_id[W_WITH] == 0] {
        return;
    };
    advance[];
    expr names = effect_name_list[];
    if[names == 0] {
        parse_error["'with' lists the effects granted to the import, or none"];
    };
    mut u: i64 = first;
    limit[u != 0] {
        use_set_grant[u, names];
        set u = node_next[u];
    };
}

// use header "math.h" (as m)? ({ sin, cos })?; (book 26.4.3): a use whose
// module the driver makes from the header; NF = the header name, the path
// is its stem (math), F_FOREIGN marks it
export func parse_use_header[] return[i64] {
    expr kt = advance[];
    expr n  = node_at[N_USE, kt];
    expr hw = cur_tok[];
    if[cur_kind[] == T_IDENT] {
        // use header "x.h" (the older spelling of use "x.h")
        if[range_is[tok_txt[hw], as_tok[hw].len, "header"] == 0] {
            parse_error["expected 'use \"name.h\"'"];
        };
        advance[];
    };
    expr st = advance[];
    // the token keeps its quotes
    expr hp = tok_txt[st] +% 1;
    expr hn = as_tok[st].len -% 2;
    use_set_header[n, fe_cstr_of[hp, hn]];
    use_mark_header[n];
    // the stem: after the last /, before the last ., lower case
    mut b0: i64 = 0;
    mut e0: i64 = hn;
    mut i: i64  = 0;
    limit[i < hn][i +%= 1] {
        if[byte_at[hp, i] == '/' as i64] {
            set b0 = i +% 1;
        };
    };
    set i = hn -% 1;
    limit[i > b0][i -%= 1] {
        if[byte_at[hp, i] == '.' as i64] {
            set e0 = i;
            break;
        };
    };
    expr sb = buf_new[32];
    set i   = b0;
    limit[i < e0][i +%= 1] {
        mut c: i64 = byte_at[hp, i];
        if[c >= 65 && c <= 90] {
            set c = c +% 32;
        };
        if[is_ident_char[c] == 0] {
            set c = 95;
        };
        buf_byte[sb, c];
    };
    expr stem = node_at[N_IDENT, st];
    ident_set_name[stem, cstr_at[buf_cstr_copy[sb]]];
    ident_set_name_len[stem, buf_len[sb]];
    use_set_path[n, stem];
    if[accept[KW_AS] == 1] {
        expr al = expect_ident["an alias"];
        if[al != 0] {
            use_set_alias[n, node_text[N_IDENT, al]];
        };
    };
    if[accept[T_LBRACE] == 1] {
        expr head = fe_alloc[8];
        limit[inside[T_RBRACE] == 1] {
            expr it = expect_ident["a declaration of the header"];
            if[it == 0] {
                break;
            };
            list_append[head, node_text[N_IDENT, it]];
            if[accept[T_COMMA] == 0] {
                break;
            };
        };
        expect[T_RBRACE, "'}'"];
        use_set_items[n, list_first[head]];
    };
    accept[T_SEMI];
    return n;
}

// use[...] as a statement (book 18.5.7): its names are bound to the end of
// the enclosing block. A C header is a file-level import only.
mut G_local_uses: i64 = 0; // the source's block uses: cells [node, next]

// the block uses parsed since the last call (book 18.5.7), as a cell list
export func local_uses_take[] return[i64] {
    expr l           = G_local_uses;
    set G_local_uses = 0;
    return l;
}

export func parse_use_local[] return[i64] {
    if[(peek_kind[1] == T_IDENT && peek_kind[2] == T_STR) || peek_kind[1] == T_STR] {
        parse_error["a C header is imported at file level; move this use above the function"];
        sync_stmt[];
        return 0;
    };
    expr n     = parse_use[];
    mut u: i64 = n;
    limit[u != 0] {
        node_set_flags[u, node_flags[u] | F_LOCAL_USE];
        @unsafe {
            expr cell                                  = fe_alloc[16];
            set deref[bitcast[cell, rawptr], i64]      = u;
            set deref[bitcast[cell +% 8, rawptr], i64] = G_local_uses;
            set G_local_uses                           = cell;
        };
        set u = node_next[u];
    };
    return n;
}
