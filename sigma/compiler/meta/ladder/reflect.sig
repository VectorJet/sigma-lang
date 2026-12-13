// meta/ladder/reflect — @typeInfo[T], compile-time reflection over the type graph.
//
// .size .align .kind .family are folded to constants; no type object exists at run time.

// @typeInfo[T].size / .align / .kind (book 22.5), folded

use[
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_CSTR,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_FUNC,
    TY_IFACE,
    TY_INT,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_UNION,
    from defs
];
use[buf_cstr_copy, buf_int, buf_new, cstr_addr, cstr_at, cstr_len, range_is from rt];
use[node_b from node];
use[as_ty from records];
use[ty_align, ty_error, ty_size from sigma::compiler::infrastructure::types::database];
use[meta_family_of, meta_name from sigma::compiler::meta::types::family];
use[msg_name, sem_err from sigma::compiler::infrastructure::sema::report];
use[make_str_lit from sigma::compiler::features::comptime::check];
use[resolve_type from sigma::compiler::features::types::check];
use[check_expr, fold_int_text, set_ty from sigma::compiler::core::hooks];

export func check_type_info[n: i64, obj: i64, name: i64, nlen: i64] return[i64] {
    expr t = resolve_type[node_b[obj]];
    if[as_ty[t].kind == TY_ERROR] {
        return set_ty[n, ty_error[]];
    };
    if[range_is[name, nlen, "size"] == 1 || range_is[name, nlen, "align"] == 1] {
        mut v: i64 = ty_size[t];
        if[range_is[name, nlen, "align"] == 1] {
            set v = ty_align[t];
        };
        expr b = buf_new[24];
        buf_int[b, v];
        fold_int_text[n, cstr_at[buf_cstr_copy[b]], 0];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "family"] == 1] {
        // the meta-type family (book 1.1)
        expr fam      = meta_family_of[t];
        mut fn0: cstr = "none";
        if[fam != 0] {
            set fn0 = cstr_at[meta_name[fam]];
        };
        make_str_lit[n, fn0, cstr_len[fn0]];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "name"] == 1] {
        expr tn: cstr = cstr_at[as_ty[t].name];
        make_str_lit[n, tn, cstr_len[tn]];
        return check_expr[n, 0];
    };
    if[range_is[name, nlen, "kind"] == 1] {
        expr kn: cstr = cstr_at[type_kind_name[t]];
        make_str_lit[n, kn, cstr_len[kn]];
        return check_expr[n, 0];
    };
    sem_err[
        "C029",
        n,
        msg_name["@typeInfo has name, kind, family, size and align, not '", name, nlen, "'"],
    ];
    return set_ty[n, ty_error[]];
}

export func type_kind_name[t: i64] return[i64] {
    @unsafe {
        expr k = deref[bitcast[t, rawptr], i64];
        if[k == TY_INT] { return cstr_addr["int"]; };
        if[k == TY_BOOL] { return cstr_addr["bool"]; };
        if[k == TY_CHAR] { return cstr_addr["char"]; };
        if[k == TY_F32 || k == TY_F64] { return cstr_addr["float"]; };
        if[k == TY_STR] { return cstr_addr["str"]; };
        if[k == TY_CSTR] { return cstr_addr["cstr"]; };
        if[k == TY_PTR || k == TY_RAWPTR] { return cstr_addr["ptr"]; };
        if[k == TY_ARRAY] { return cstr_addr["array"]; };
        if[k == TY_SLICE] { return cstr_addr["slice"]; };
        if[k == TY_STORE] { return cstr_addr["store"]; };
        if[k == TY_UNION] { return cstr_addr["union"]; };
        if[k == TY_TUPLE] { return cstr_addr["tuple"]; };
        if[k == TY_FUNC] { return cstr_addr["func"]; };
        if[k == TY_CLOSURE] { return cstr_addr["closure"]; };
        if[k == TY_IFACE] { return cstr_addr["interface"]; };
        return cstr_addr["other"];
    };
}
