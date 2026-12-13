// compiler/production/astdump.sig — the AST as S-expressions (sigc --ast),
// for testing the parser.
//
//   (func add (param a (ident i64)) ... (block (return (+ (ident a) ...))))

declare op[astdump_abi] = @asm {
section .bss
alignb 8
ffi_align_slot resq 1
section .text
};

declare func[ast_kind_name(k[int])] return[ptr] {
    if[k == N_PROGRAM] { return "program"; };
    if[k == N_FUNC] { return "func"; };
    if[k == N_OPDECL] { return "op"; };
    if[k == N_PARAM] { return "param"; };
    if[k == N_STORE] { return "store"; };
    if[k == N_CONSTRAINT] { return "constraint"; };
    if[k == N_DEFAULTS] { return "defaults"; };
    if[k == N_FIELD] { return "field"; };
    if[k == N_VARIANT] { return "variant"; };
    if[k == N_CONST] { return "const"; };
    if[k == N_BIND] { return "bind"; };
    if[k == N_TYPEDEF] { return "type"; };
    if[k == N_USE] { return "use"; };
    if[k == N_MODE] { return "mode"; };
    if[k == N_ERRSET] { return "errset"; };
    if[k == N_FOREIGN] { return "foreign"; };
    if[k == N_OPAQUE] { return "opaque"; };
    if[k == N_ATTR] { return "attr"; };
    if[k == N_BLOCK] { return "block"; };
    if[k == N_SET] { return "set"; };
    if[k == N_RETURN] { return "return"; };
    if[k == N_BREAK] { return "break"; };
    if[k == N_CONTINUE] { return "continue"; };
    if[k == N_HALT] { return "halt"; };
    if[k == N_GUARD] { return "guard"; };
    if[k == N_IF] { return "if"; };
    if[k == N_LIMIT] { return "limit"; };
    if[k == N_OVER] { return "over"; };
    if[k == N_MATCH] { return "match"; };
    if[k == N_ARM] { return "arm"; };
    if[k == N_EVAL] { return "eval"; };
    if[k == N_OPSTMT] { return "opstmt"; };
    if[k == N_EXPRSTMT] { return "exprstmt"; };
    if[k == N_DEFER] { return "defer"; };
    if[k == N_COMPTIME] { return "comptime"; };
    if[k == N_BASE] { return "base"; };
    if[k == N_ASSIGN] { return "assign"; };
    if[k == N_INT] { return "int"; };
    if[k == N_FLOAT] { return "float"; };
    if[k == N_STR] { return "str"; };
    if[k == N_CHAR] { return "char"; };
    if[k == N_BYTE] { return "byte"; };
    if[k == N_BOOL] { return "bool"; };
    if[k == N_NULL] { return "null"; };
    if[k == N_INFTY] { return "infty"; };
    if[k == N_IDENT] { return "ident"; };
    if[k == N_MEMBER] { return "member"; };
    if[k == N_APPLY] { return "apply"; };
    if[k == N_UNARY] { return "unary"; };
    if[k == N_BINARY] { return "binary"; };
    if[k == N_ADDR] { return "addr"; };
    if[k == N_DEREF] { return "deref"; };
    if[k == N_AS] { return "as"; };
    if[k == N_NAMEDARG] { return "named"; };
    if[k == N_TUPLE] { return "tuple"; };
    if[k == N_RANGE] { return "range"; };
    if[k == N_TRY] { return "try"; };
    if[k == N_CATCH] { return "catch"; };
    if[k == N_ARRAYLIT] { return "array"; };
    if[k == N_WILD] { return "_"; };
    if[k == N_ATNAME] { return "at"; };
    if[k == N_RAWBLOCK] { return "raw"; };
    if[k == N_TYPEFUNC] { return "functype"; };
    if[k == N_TYPEUNION] { return "union"; };
    if[k == N_EVALEXPR] { return "evalexpr"; };
    if[k == N_BLOCKEXPR] { return "blockexpr"; };
    if[k == N_CLOSURE] { return "closure"; };
    if[k == N_BUILD] { return "build"; };
    if[k == N_PROP] { return "prop"; };
    if[k == N_LINK] { return "link"; };
    if[k == N_LINKSEC] { return "section"; };
    return "?";
}

// node kinds whose (a, b) is text
declare func[ast_has_text(k[int])] return[int] {
    if[k == N_FUNC || k == N_OPDECL || k == N_PARAM || k == N_STORE || k == N_FIELD || k == N_VARIANT || k == N_CONST || k == N_BIND || k == N_TYPEDEF || k == N_MODE || k == N_ERRSET || k == N_OVER] {
        return 1;
    };
    if[k == N_INT || k == N_FLOAT || k == N_STR || k == N_CHAR || k == N_BYTE || k == N_IDENT || k == N_NAMEDARG || k == N_ATNAME || k == N_OPAQUE || k == N_BUILD || k == N_PROP || k == N_LINKSEC] {
        return 1;
    };
    return 0;
}

declare func[ast_dump(n[ptr])] return[void] {
    expr[b] = buf_new[65536];
    eval ast_dump_node[b, n, 0];
    eval buf_byte[b, 10];
    eval out_buf[1, b];
}

declare func[ast_dump_list(b[ptr], n[ptr], depth[int])] return[void] {
    mut expr[x] = n;
    limit[][x != 0][] {
        eval ast_dump_node[b, x, depth];
        op set[x] = qword[x + NNEXT];
    };
}

declare func[ast_indent(b[ptr], depth[int])] return[void] {
    eval buf_byte[b, 10];
    mut expr[k] = 0;
    limit[][k < depth][k += 1] {
        eval buf_cstr[b, "  "];
    };
}

declare func[ast_dump_node(b[ptr], n[ptr], depth[int])] return[void] {
    eval ast_indent[b, depth];
    if[n == 0] {
        eval buf_cstr[b, "()"];
        return;
    };
    expr[k] = qword[n];
    eval buf_byte[b, 40];
    eval buf_cstr[b, ast_kind_name[k]];
    if[ast_has_text[k] == 1 && qword[n + NA] != 0] {
        eval buf_byte[b, 32];
        eval buf_mem[b, qword[n + NA], qword[n + NB]];
    };
    if[k == N_BOOL] {
        eval buf_byte[b, 32];
        eval buf_int[b, qword[n + NA]];
    };
    if[k == N_UNARY || k == N_BINARY || k == N_SET || k == N_ASSIGN] {
        eval buf_cstr[b, " op="];
        if[k == N_UNARY || k == N_BINARY] {
            eval buf_int[b, qword[n + NA]];
        } else {
            eval buf_int[b, qword[n + NC]];
        };
    };
    if[k == N_MEMBER] {
        eval buf_byte[b, 32];
        eval buf_mem[b, qword[n + NB], qword[n + NC]];
    };
    if[qword[n + NFLAGS] != 0] {
        eval buf_cstr[b, " flags="];
        eval buf_int[b, qword[n + NFLAGS]];
    };
    // children
    if[k == N_PROGRAM || k == N_BLOCK || k == N_TUPLE || k == N_ARRAYLIT || k == N_TYPEUNION || k == N_USE] {
        eval ast_dump_list[b, qword[n + NA], depth + 1];
    } elif[k == N_FUNC || k == N_OPDECL] {
        eval ast_dump_list[b, qword[n + NF], depth + 1];
        eval ast_dump_list[b, qword[n + NC], depth + 1];
        eval ast_dump_node[b, qword[n + ND], depth + 1];
        eval ast_dump_node[b, qword[n + NE], depth + 1];
    } elif[k == N_PARAM || k == N_FIELD || k == N_CONST || k == N_BIND || k == N_TYPEDEF] {
        eval ast_dump_node[b, qword[n + NC], depth + 1];
        if[k != N_PARAM && k != N_TYPEDEF] {
            eval ast_dump_node[b, qword[n + ND], depth + 1];
        };
    } elif[k == N_STORE || k == N_ERRSET || k == N_FOREIGN] {
        eval ast_dump_node[b, qword[n + ND], depth + 1];
        eval ast_dump_list[b, qword[n + NC], depth + 1];
    } elif[k == N_VARIANT] {
        eval ast_dump_list[b, qword[n + NC], depth + 1];
    } elif[k == N_SET || k == N_ASSIGN] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_node[b, qword[n + NB], depth + 1];
    } elif[k == N_RETURN || k == N_EVAL || k == N_OPSTMT || k == N_EXPRSTMT || k == N_DEFER || k == N_COMPTIME || k == N_ADDR || k == N_TRY || k == N_EVALEXPR || k == N_BLOCKEXPR] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
    } elif[k == N_GUARD] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_node[b, qword[n + NB], depth + 1];
    } elif[k == N_IF] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_node[b, qword[n + NB], depth + 1];
        if[qword[n + NC] != 0] {
            eval ast_dump_node[b, qword[n + NC], depth + 1];
        };
    } elif[k == N_LIMIT] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_node[b, qword[n + NB], depth + 1];
        eval ast_dump_node[b, qword[n + NC], depth + 1];
        eval ast_dump_node[b, qword[n + ND], depth + 1];
    } elif[k == N_OVER] {
        eval ast_dump_node[b, qword[n + NC], depth + 1];
        eval ast_dump_node[b, qword[n + ND], depth + 1];
        eval ast_dump_node[b, qword[n + NE], depth + 1];
        eval ast_dump_node[b, qword[n + NF], depth + 1];
    } elif[k == N_MATCH] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_list[b, qword[n + NB], depth + 1];
    } elif[k == N_ARM] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        if[qword[n + NB] != 0] {
            eval ast_dump_node[b, qword[n + NB], depth + 1];
        };
        eval ast_dump_node[b, qword[n + NC], depth + 1];
    } elif[k == N_BASE] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_node[b, qword[n + NB], depth + 1];
        eval ast_dump_node[b, qword[n + NC], depth + 1];
    } elif[k == N_MEMBER || k == N_UNARY] {
        if[k == N_MEMBER] {
            eval ast_dump_node[b, qword[n + NA], depth + 1];
        } else {
            eval ast_dump_node[b, qword[n + NB], depth + 1];
        };
    } elif[k == N_APPLY || k == N_CATCH] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_list[b, qword[n + NB], depth + 1];
        if[k == N_CATCH && qword[n + NC] != 0] {
            eval ast_dump_node[b, qword[n + NC], depth + 1];
        };
    } elif[k == N_BINARY] {
        eval ast_dump_node[b, qword[n + NB], depth + 1];
        eval ast_dump_node[b, qword[n + NC], depth + 1];
    } elif[k == N_DEREF || k == N_AS] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        if[qword[n + NB] != 0] {
            eval ast_dump_node[b, qword[n + NB], depth + 1];
        };
    } elif[k == N_NAMEDARG || k == N_PROP || k == N_LINKSEC] {
        eval ast_dump_node[b, qword[n + NC], depth + 1];
    } elif[k == N_BUILD] {
        eval ast_dump_list[b, qword[n + NC], depth + 1];
    } elif[k == N_LINK] {
        eval ast_dump_list[b, qword[n + NA], depth + 1];
    } elif[k == N_RANGE] {
        eval ast_dump_node[b, qword[n + NA], depth + 1];
        eval ast_dump_node[b, qword[n + NB], depth + 1];
    } elif[k == N_TYPEFUNC] {
        eval ast_dump_list[b, qword[n + NA], depth + 1];
        eval ast_dump_node[b, qword[n + NB], depth + 1];
    } elif[k == N_CLOSURE] {
        eval ast_dump_list[b, qword[n + NA], depth + 1];
        eval ast_dump_list[b, qword[n + NB], depth + 1];
        eval ast_dump_node[b, qword[n + NC], depth + 1];
        eval ast_dump_node[b, qword[n + ND], depth + 1];
    };
    eval buf_byte[b, 41];
}
