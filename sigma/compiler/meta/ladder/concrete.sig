// meta/ladder/concrete — meta-types are never instantiated (book 1.2 rule 3).
//
// A meta-type where storage or a signature needs a concrete type is S086.

// a meta-type where storage or a signature needs a concrete type is S006
// (book 1.2 rule 3: meta-types are never instantiated)

use[MF_CALLABLE, TY_META from defs];
use[buf_cstr, buf_cstr_copy, buf_new, cstr_addr, cstr_at, cstr_len from rt];
use[as_ty from records];
use[zork_ref from sigma::zork::context];
use[ty_error from sigma::compiler::infrastructure::types::database];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];

export func concrete_type[t: i64, n: i64, what_text: cstr] return[i64] {
    expr what = cstr_addr[what_text];
    if[t == 0 || as_ty[t].kind != TY_META] {
        return t;
    };
    if[as_ty[t].a == MF_CALLABLE] {
        zork_ref["13.13"];
        sem_err[
            "S086",
            n,
            msg_name[
                "",
                what,
                cstr_len[what_text],
                " cannot be bare callable: give a concrete func[...] or closure[...] signature",
            ],
        ];
        return ty_error[];
    };
    expr b = buf_new[96];
    buf_cstr[b, what_text];
    buf_cstr[b, " needs a concrete type, not the meta-type "];
    buf_cstr[b, cstr_at[as_ty[t].name]];
    buf_cstr[b, " (use it as a generic bound)"];
    sem_err["S086", n, cstr_at[buf_cstr_copy[b]]];
    return ty_error[];
}
