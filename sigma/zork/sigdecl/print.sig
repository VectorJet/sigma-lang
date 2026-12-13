/*
 * zork/sigdecl/print — a sigdecl model as canonical Sigma source.
 *
 * The inverse of zork/sigdecl/build: what English -> Sigma produces, and what
 * Zork's `= try:` rows show. The output is always parsed again by the real
 * frontend before it is shown (sigdecl's round trip), so a printer bug is an
 * error, never invalid advice.
 */

use[
    SDF_COMPTIME,
    SDF_EXPORT,
    SDF_ISOLATED,
    SDF_MUT,
    SDF_OP,
    SDF_PUBLIC,
    SDF_PURE,
    SDF_READONLY,
    SDF_UNSAFE,
    SDQ_INOUT,
    SDQ_MUT,
    SDQ_NOESCAPE,
    SDQ_OWN,
    SDT_APPLY,
    SDT_ARRAY,
    SDT_CLOSURE,
    SDT_FUNC,
    SDT_INT,
    SDT_LIT,
    SDT_NAMED,
    SDT_OPTION,
    SDT_PRIM,
    SDT_PTR,
    SDT_QUAL,
    SDT_RANGE,
    SDT_RESULT,
    SDT_SLICE,
    SDT_UNION,
    SD_ALIAS,
    SD_BINDING,
    SD_CONST,
    SD_FUNC,
    SD_STORE,
    SD_TYPE,
    from kinds
];
use[buf_byte, buf_cstr, buf_mem from rt];
use[sd_a, sd_b, sd_c, sd_flags, sd_kind, sd_name, sd_name_len, sd_next from sigma::zork::sigdecl::model];

func sd_print_list[b: i64, l: i64] {
    mut it: i64 = l;
    limit[it != 0] {
        sd_print_type[b, it];
        if[sd_next[it] != 0] {
            buf_cstr[b, ", "];
        };
        set it = sd_next[it];
    };
}

func sd_qual_kw[q: i64] return[cstr] {
    if[q == SDQ_OWN] { return "own"; };
    if[q == SDQ_MUT] { return "mut"; };
    if[q == SDQ_INOUT] { return "inout"; };
    if[q == SDQ_NOESCAPE] { return "noescape"; };
    return "isolated";
}

export func sd_print_type[b: i64, r: i64] {
    if[r == 0] {
        return;
    };
    expr k = sd_kind[r];
    if[k == SDT_INT || k == SDT_PRIM || k == SDT_NAMED || k == SDT_LIT] {
        buf_mem[b, sd_name[r], sd_name_len[r]];
    } elif[k == SDT_RANGE] {
        buf_cstr[b, "int["];
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_cstr[b, ", "];
        sd_print_type[b, sd_c[r]];
        buf_byte[b, 93];
    } elif[k == SDT_PTR || k == SDT_SLICE] {
        if[k == SDT_PTR] {
            buf_cstr[b, "ptr["];
        } else {
            buf_cstr[b, "slice["];
        };
        sd_print_type[b, sd_a[r]];
        buf_byte[b, 93];
    } elif[k == SDT_ARRAY] {
        buf_cstr[b, "array["];
        sd_print_type[b, sd_a[r]];
        buf_cstr[b, ", "];
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_byte[b, 93];
    } elif[k == SDT_FUNC || k == SDT_CLOSURE] {
        if[k == SDT_FUNC] {
            buf_cstr[b, "func["];
        } else {
            buf_cstr[b, "closure["];
        };
        sd_print_list[b, sd_b[r]];
        buf_cstr[b, "] return["];
        if[sd_a[r] == 0] {
            buf_cstr[b, "void"];
        } else {
            sd_print_type[b, sd_a[r]];
        };
        buf_byte[b, 93];
    } elif[k == SDT_OPTION] {
        sd_print_type[b, sd_a[r]];
        buf_byte[b, 63];
    } elif[k == SDT_RESULT] {
        sd_print_type[b, sd_a[r]];
        buf_byte[b, 33];
        sd_print_type[b, sd_b[r]];
    } elif[k == SDT_UNION] {
        mut it: i64 = sd_b[r];
        limit[it != 0] {
            sd_print_type[b, it];
            if[sd_next[it] != 0] {
                buf_cstr[b, " | "];
            };
            set it = sd_next[it];
        };
    } elif[k == SDT_QUAL] {
        buf_cstr[b, sd_qual_kw[sd_c[r]]];
        buf_byte[b, 32];
        sd_print_type[b, sd_a[r]];
    } elif[k == SDT_APPLY] {
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_byte[b, 91];
        sd_print_list[b, sd_b[r]];
        buf_byte[b, 93];
    } else {
        buf_cstr[b, "any"];
    };
}

// "name: T" items
func sd_print_named[b: i64, l: i64, sep: i64] {
    mut it: i64 = l;
    limit[it != 0] {
        buf_mem[b, sd_name[it], sd_name_len[it]];
        buf_cstr[b, ": "];
        sd_print_type[b, sd_a[it]];
        if[sd_next[it] != 0 || sep == 59] {
            buf_byte[b, sep];
            buf_byte[b, 32];
        };
        set it = sd_next[it];
    };
}

// a declaration as Sigma: the signature only (a body or value is `...`)
export func sd_print[b: i64, r: i64] {
    expr k = sd_kind[r];
    expr f = sd_flags[r];
    if[k == SD_TYPE] {
        sd_print_type[b, sd_a[r]];
        return;
    };
    if[(f & SDF_PUBLIC) != 0] { buf_cstr[b, "public "]; };
    if[(f & SDF_EXPORT) != 0] { buf_cstr[b, "export "]; };
    if[k == SD_BINDING || k == SD_CONST] {
        if[k == SD_CONST] {
            buf_cstr[b, "const "];
        } elif[(f & SDF_MUT) != 0] {
            buf_cstr[b, "mut "];
        } else {
            buf_cstr[b, "expr "];
        };
        buf_mem[b, sd_name[r], sd_name_len[r]];
        if[sd_a[r] != 0] {
            buf_cstr[b, ": "];
            sd_print_type[b, sd_a[r]];
        };
        if[sd_c[r] != 0] {
            // the literal initial value, as written
            buf_cstr[b, " = "];
            sd_print_type[b, sd_c[r]];
        };
        buf_byte[b, 59];
    } elif[k == SD_ALIAS] {
        buf_cstr[b, "type "];
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_cstr[b, " = "];
        sd_print_type[b, sd_a[r]];
        buf_byte[b, 59];
    } elif[k == SD_STORE] {
        buf_cstr[b, "store "];
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_cstr[b, " { "];
        sd_print_named[b, sd_b[r], 59];
        buf_byte[b, 125];
    } elif[k == SD_FUNC] {
        if[(f & SDF_COMPTIME) != 0] { buf_cstr[b, "@comptime "]; };
        if[(f & SDF_PURE) != 0] { buf_cstr[b, "pure "]; };
        if[(f & SDF_READONLY) != 0] { buf_cstr[b, "readonly "]; };
        if[(f & SDF_ISOLATED) != 0] { buf_cstr[b, "isolated "]; };
        if[(f & SDF_UNSAFE) != 0] { buf_cstr[b, "@unsafe "]; };
        if[(f & SDF_OP) != 0] {
            buf_cstr[b, "op "];
        } else {
            buf_cstr[b, "func "];
        };
        buf_mem[b, sd_name[r], sd_name_len[r]];
        buf_byte[b, 91];
        sd_print_named[b, sd_b[r], 44];
        buf_byte[b, 93];
        if[sd_a[r] != 0] {
            buf_cstr[b, " return["];
            sd_print_type[b, sd_a[r]];
            buf_byte[b, 93];
        };
        buf_cstr[b, ";"];
    };
}
