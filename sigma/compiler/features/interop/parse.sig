// features/interop/parse — `foreign "C" { ... }` blocks (book ch. 26).

use[F_FOREIGN, F_INTERNC, T_LBRACE, T_RBRACE, T_SEMI, T_STR from defs];
use[KW_EXPR, KW_FUNC, N_FOREIGN, N_FUNC, N_STR from syntax];
use[fe_alloc, range_is from rt];
use[node_flags, node_set_flags from node];
use[as_tok, tok_txt from records];
use[parse_modifiers, parse_opaque from sigma::compiler::core::hooks];
use[
    accept,
    advance,
    cur_kind,
    cur_tok,
    expect,
    gget_G_pos,
    inside,
    list_append,
    list_first,
    node_at,
    node_text,
    sync_stmt,
    from sigma::compiler::infrastructure::parser::cursor
];
use[parse_bind from sigma::compiler::features::bindings::parse];
use[parse_func from sigma::compiler::features::functions::parse];
use[foreign_set_decls, foreign_set_lang from sigma::compiler::features::interop::ast];

// foreign "C" { func ...; }
export func parse_foreign[] return[i64] {
    expr kt            = advance[];
    expr n             = node_at[N_FOREIGN, kt];
    mut abi_flags: i64 = F_FOREIGN;
    if[cur_kind[] == T_STR] {
        expr abit = cur_tok[];
        if[range_is[tok_txt[abit], as_tok[abit].len, "\"sigcc\""] == 1] {
            // functions an internc block defines (book 26.4.1)
            set abi_flags = F_FOREIGN | F_INTERNC;
        };
        foreign_set_lang[n, node_text[N_STR, advance[]]];
    };
    if[expect[T_LBRACE, "'{'"] == 0] {
        sync_stmt[];
        return n;
    };
    expr head = fe_alloc[8];
    limit[inside[T_RBRACE] == 1] {
        expr before = gget_G_pos[];
        parse_modifiers[];
        if[cur_kind[] == KW_FUNC] {
            expr f = parse_func[N_FUNC];
            node_set_flags[f, node_flags[f] | abi_flags];
            list_append[head, f];
        } elif[cur_kind[] == KW_EXPR] {
            // the C library's global variable (book 26.4.3)
            expr g = parse_bind[];
            if[g != 0] {
                node_set_flags[g, node_flags[g] | abi_flags];
                list_append[head, g];
            };
        } else {
            list_append[head, parse_opaque[]];
        };
        if[gget_G_pos[] == before] {
            advance[];
        };
    };
    expect[T_RBRACE, "'}'"];
    accept[T_SEMI];
    foreign_set_decls[n, list_first[head]];
    return n;
}
