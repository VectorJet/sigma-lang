/*
 * std/syntax/kinds — the compiler's numbers onto the public enums, and each
 * kind's roles onto its node slots (a..f, core/syntax.sig's layout comments).
 * Internal to std::syntax: the only place that knows N_*, T_*, TY_*, SK_*.
 *
 * Slots: 1..6 = a..f, 0 = the kind has no such role. A list role's slot
 * holds the first node of a node_next chain.
 */

use[
    AK_CALL,
    AK_CONSTREF,
    AK_FIELD,
    AK_FUNCREF,
    AK_INDEX,
    AK_INSTANCE,
    AK_LEN,
    AK_MODREF,
    AK_OLD,
    AK_OPCALL,
    AK_OUT,
    AK_PANIC,
    AK_PRINT,
    AK_SIZEOF,
    AK_SLICE,
    AK_SWAP,
    AK_TAG,
    AK_TAKE,
    AK_TYPEAPP,
    AK_VARIANT,
    F_CSTR,
    F_UNSAFE,
    KW_BASE,
    SK_ALIAS,
    SK_CONST,
    SK_FIELD,
    SK_FUNC,
    SK_GLOBAL,
    SK_IFACE,
    SK_LOCAL,
    SK_NS,
    SK_OP,
    SK_PARAM,
    SK_STORE,
    SK_TYPE,
    SK_VARIANT,
    TY_ANY,
    TY_ARRAY,
    TY_BOOL,
    TY_CHAR,
    TY_CLOSURE,
    TY_CSTR,
    TY_ERROR,
    TY_F32,
    TY_F64,
    TY_FUNC,
    TY_INT,
    TY_META,
    TY_NULL,
    TY_PTR,
    TY_RAWPTR,
    TY_SLICE,
    TY_STORE,
    TY_STR,
    TY_TUPLE,
    TY_UNION,
    TY_VOID,
    T_AMP,
    T_ANDAND,
    T_ARROW,
    T_AT,
    T_ATNAME,
    T_BANG,
    T_BYTE,
    T_CARET,
    T_CHAR,
    T_COLON,
    T_COMMA,
    T_CSTR,
    T_DCOLON,
    T_DOT,
    T_DOTDOT,
    T_EOF,
    T_EQ,
    T_EQEQ,
    T_FATARROW,
    T_FLOAT,
    T_GE,
    T_GT,
    T_HASH,
    T_IDENT,
    T_INT,
    T_LBRACE,
    T_LBRACK,
    T_LE,
    T_LPAREN,
    T_LT,
    T_MINUS,
    T_MINUSS,
    T_MINUSW,
    T_NE,
    T_OROR,
    T_PERCENT,
    T_PIPE,
    T_PLUS,
    T_PLUSPLUS,
    T_PLUSS,
    T_PLUSW,
    T_QUESTION,
    T_RAWBLOCK,
    T_RBRACE,
    T_RBRACK,
    T_ROTL,
    T_ROTR,
    T_RPAREN,
    T_RSTR,
    T_SEMI,
    T_SHL,
    T_SHR,
    T_SLASH,
    T_STAR,
    T_STARS,
    T_STARSTAR,
    T_STARW,
    T_STR,
    T_TILDE,
    T_XOR,
    from defs
];
use[
    KW_AND,
    KW_NOT,
    KW_OR,
    KW_XOR,
    N_ADDR,
    N_APPLY,
    N_ARM,
    N_ARRAYLIT,
    N_AS,
    N_ASSIGN,
    N_ATNAME,
    N_ATTR,
    N_BINARY,
    N_BIND,
    N_BLOCK,
    N_BLOCKEXPR,
    N_BOOL,
    N_BREAK,
    N_BYTE,
    N_CATCH,
    N_CHAR,
    N_CLOSURE,
    N_COMPTIME,
    N_CONST,
    N_CONTINUE,
    N_DEFER,
    N_DEREF,
    N_ERRSET,
    N_EXPRSTMT,
    N_FIELD,
    N_FLOAT,
    N_FOREIGN,
    N_FUNC,
    N_GUARD,
    N_HALT,
    N_HANDLE,
    N_HARM,
    N_IDENT,
    N_IF,
    N_INT,
    N_LIMIT,
    N_MATCH,
    N_MEMBER,
    N_MODE,
    N_NAMEDARG,
    N_NULL,
    N_OPDECL,
    N_OVER,
    N_PARAM,
    N_PROGRAM,
    N_RANGE,
    N_RAWBLOCK,
    N_RESUME,
    N_RETURN,
    N_SET,
    N_STORE,
    N_STR,
    N_SYNTAX,
    N_TRY,
    N_TUPLE,
    N_TYPEDEF,
    N_TYPEFUNC,
    N_TYPEUNION,
    N_UNARY,
    N_USE,
    N_VARIANT,
    N_VARIANTPAT,
    N_WILD,
    from syntax
];
use[node_flags, node_kind from node];

func kind_of[n: i64] return[Kind] {
    if[n == 0] {
        return Kind.Other;
    };
    expr k = node_kind[n];
    if[k == N_PROGRAM] { return Kind.Module; };
    if[k == N_USE] { return Kind.Use; };
    if[k == N_MODE] { return Kind.Mode; };
    if[k == N_FUNC] { return Kind.Func; };
    if[k == N_OPDECL] { return Kind.OpDecl; };
    if[k == N_PARAM] { return Kind.Param; };
    if[k == N_STORE] { return Kind.Store; };
    if[k == N_FIELD] { return Kind.Field; };
    if[k == N_VARIANT] { return Kind.Variant; };
    if[k == N_ERRSET] { return Kind.ErrorSet; };
    if[k == N_CONST] { return Kind.Const; };
    if[k == N_TYPEDEF] { return Kind.TypeAlias; };
    if[k == N_ATTR] { return Kind.Attr; };
    if[k == N_SYNTAX] { return Kind.Syntax; };
    if[k == N_COMPTIME] { return Kind.Comptime; };
    if[k == N_FOREIGN] { return Kind.Foreign; };
    if[k == N_BLOCK] {
        if[(node_flags[n] & F_UNSAFE) != 0] {
            return Kind.UnsafeBlock;
        };
        return Kind.Block;
    };
    if[k == N_BLOCKEXPR] { return Kind.Block; };
    if[k == N_BIND] { return Kind.Bind; };
    if[k == N_SET || k == N_ASSIGN] { return Kind.Set; };
    if[k == N_EXPRSTMT] { return Kind.ExprStmt; };
    if[k == N_IF] { return Kind.If; };
    if[k == N_LIMIT] { return Kind.Limit; };
    if[k == N_OVER] { return Kind.Over; };
    if[k == N_MATCH] { return Kind.Match; };
    if[k == N_ARM] { return Kind.Arm; };
    if[k == N_GUARD] { return Kind.Guard; };
    if[k == N_DEFER] { return Kind.Defer; };
    if[k == N_RETURN] { return Kind.Return; };
    if[k == N_BREAK] { return Kind.Break; };
    if[k == N_CONTINUE] { return Kind.Continue; };
    if[k == N_HALT] { return Kind.Halt; };
    if[k == N_TRY] { return Kind.Try; };
    if[k == N_CATCH] { return Kind.Catch; };
    if[k == N_RAWBLOCK] { return Kind.Asm; };
    if[k == N_ATNAME] { return Kind.AtName; };
    if[k == N_IDENT] { return Kind.Ident; };
    if[k == N_INT] { return Kind.Int; };
    if[k == N_FLOAT] { return Kind.Float; };
    if[k == N_STR] {
        if[(node_flags[n] & F_CSTR) != 0] {
            return Kind.CStr;
        };
        return Kind.Str;
    };
    if[k == N_CHAR || k == N_BYTE] { return Kind.Char; };
    if[k == N_BOOL] { return Kind.Bool; };
    if[k == N_NULL] { return Kind.Null; };
    if[k == N_BINARY] { return Kind.Binary; };
    if[k == N_UNARY] { return Kind.Unary; };
    if[k == N_AS] { return Kind.As; };
    if[k == N_ADDR] { return Kind.Addr; };
    if[k == N_DEREF] { return Kind.Deref; };
    if[k == N_MEMBER] { return Kind.Member; };
    if[k == N_APPLY] { return Kind.Apply; };
    if[k == N_ARRAYLIT] { return Kind.ArrayLit; };
    if[k == N_TUPLE] { return Kind.Tuple; };
    if[k == N_RANGE] { return Kind.Range; };
    if[k == N_CLOSURE] { return Kind.Closure; };
    if[k == N_HANDLE] { return Kind.Handle; };
    if[k == N_HARM] { return Kind.HandlerArm; };
    if[k == N_RESUME] { return Kind.Resume; };
    if[k == N_NAMEDARG] { return Kind.NamedArg; };
    if[k == N_WILD] { return Kind.Wildcard; };
    if[k == N_VARIANTPAT] { return Kind.VariantPattern; };
    if[k == N_TYPEFUNC || k == N_TYPEUNION] { return Kind.TypeExpr; };
    return Kind.Other;
}

func is_list_role[r: Role] return[bool] {
    return r == Role.Args || r == Role.Params || r == Role.Items || r == Role.Stmts || r == Role.Arms
        || r == Role.Captures || r == Role.Elems || r == Role.Fields || r == Role.Variants || r == Role.Path
        || r == Role.Generics;
}

// the slot (1..6 = a..f) that holds role r of a node of kind k, or 0
func slot_of[k: i64, r: Role] return[i64] {
    if[k == N_PROGRAM] {
        if[r == Role.Items] { return 1; };
        return 0;
    };
    if[k == N_USE] {
        if[r == Role.Path] { return 1; };
        if[r == Role.Alias] { return 3; };
        if[r == Role.Items] { return 4; };
        return 0;
    };
    if[k == N_FUNC || k == N_OPDECL] {
        if[r == Role.Params] { return 3; };
        if[r == Role.Return] { return 4; };
        if[r == Role.Body] { return 5; };
        if[r == Role.Generics] { return 6; };
        return 0;
    };
    if[k == N_PARAM || k == N_TYPEDEF] {
        if[r == Role.Type] { return 3; };
        return 0;
    };
    if[k == N_STORE] {
        if[r == Role.Fields] { return 3; };
        if[r == Role.Constraint] { return 4; };
        return 0;
    };
    if[k == N_FIELD || k == N_CONST || k == N_BIND] {
        if[r == Role.Type] { return 3; };
        if[r == Role.Value || r == Role.Init] { return 4; };
        return 0;
    };
    if[k == N_VARIANT] {
        if[r == Role.Elems] { return 3; };
        return 0;
    };
    if[k == N_ERRSET] {
        if[r == Role.Variants] { return 3; };
        return 0;
    };
    if[k == N_ATTR] {
        if[r == Role.Value] { return 3; };
        return 0;
    };
    if[k == N_FOREIGN] {
        if[r == Role.Items] { return 3; };
        return 0;
    };
    if[k == N_COMPTIME || k == N_DEFER || k == N_BLOCKEXPR] {
        if[r == Role.Body] { return 1; };
        return 0;
    };
    if[k == N_BLOCK] {
        if[r == Role.Stmts] { return 1; };
        return 0;
    };
    if[k == N_SET || k == N_ASSIGN] {
        if[r == Role.Target] { return 1; };
        if[r == Role.Value] { return 2; };
        return 0;
    };
    if[k == N_EXPRSTMT || k == N_RETURN] {
        if[r == Role.Value] { return 1; };
        return 0;
    };
    if[k == N_IF] {
        if[r == Role.Cond] { return 1; };
        if[r == Role.Then] { return 2; };
        if[r == Role.Else] { return 3; };
        return 0;
    };
    if[k == N_LIMIT] {
        if[r == Role.Init] { return 1; };
        if[r == Role.Cond] { return 2; };
        if[r == Role.Step] { return 3; };
        if[r == Role.Body] { return 4; };
        return 0;
    };
    if[k == N_OVER] {
        if[r == Role.From] { return 3; };
        if[r == Role.To] { return 4; };
        if[r == Role.Step] { return 5; };
        if[r == Role.Body] { return 6; };
        return 0;
    };
    if[k == N_MATCH] {
        if[r == Role.Scrutinee] { return 1; };
        if[r == Role.Arms] { return 2; };
        return 0;
    };
    if[k == N_ARM] {
        if[r == Role.Pattern] { return 1; };
        if[r == Role.Guard] { return 2; };
        if[r == Role.Body] { return 3; };
        return 0;
    };
    if[k == N_GUARD] {
        if[r == Role.Cond] { return 1; };
        if[r == Role.Else] { return 2; };
        return 0;
    };
    if[k == N_TRY || k == N_ADDR] {
        if[r == Role.Operand] { return 1; };
        return 0;
    };
    if[k == N_CATCH] {
        if[r == Role.Operand] { return 1; };
        if[r == Role.Pattern] { return 2; };
        if[r == Role.Handler] { return 3; };
        return 0;
    };
    if[k == N_MEMBER] {
        if[r == Role.Object] { return 1; };
        return 0;
    };
    if[k == N_APPLY] {
        if[r == Role.Callee] { return 1; };
        if[r == Role.Args] { return 2; };
        return 0;
    };
    if[k == N_UNARY] {
        if[r == Role.Operand] { return 2; };
        return 0;
    };
    if[k == N_BINARY] {
        if[r == Role.Lhs] { return 2; };
        if[r == Role.Rhs] { return 3; };
        return 0;
    };
    if[k == N_DEREF || k == N_AS] {
        if[r == Role.Operand] { return 1; };
        if[r == Role.Type] { return 2; };
        return 0;
    };
    if[k == N_NAMEDARG] {
        if[r == Role.Value] { return 3; };
        return 0;
    };
    if[k == N_TUPLE || k == N_ARRAYLIT] {
        if[r == Role.Elems] { return 1; };
        return 0;
    };
    if[k == N_RANGE] {
        if[r == Role.Lo] { return 1; };
        if[r == Role.Hi] { return 2; };
        return 0;
    };
    if[k == N_CLOSURE] {
        if[r == Role.Captures] { return 1; };
        if[r == Role.Params] { return 2; };
        if[r == Role.Return] { return 3; };
        if[r == Role.Body] { return 4; };
        return 0;
    };
    if[k == N_HANDLE] {
        if[r == Role.Body] { return 1; };
        if[r == Role.Arms] { return 2; };
        return 0;
    };
    if[k == N_HARM] {
        if[r == Role.Callee] { return 1; };
        if[r == Role.Params] { return 2; };
        if[r == Role.Body] { return 3; };
        return 0;
    };
    if[k == N_RESUME] {
        if[r == Role.Value] { return 1; };
        return 0;
    };
    if[k == N_VARIANTPAT] {
        if[r == Role.Callee] { return 1; };
        if[r == Role.Elems] { return 2; };
        return 0;
    };
    if[k == N_TYPEFUNC] {
        if[r == Role.Params] { return 1; };
        if[r == Role.Return] { return 2; };
        return 0;
    };
    if[k == N_TYPEUNION] {
        if[r == Role.Elems] { return 1; };
        return 0;
    };
    return 0;
}

// the slot that holds a name (pointer; its length is in the next slot), or 0
func name_slot[k: i64] return[i64] {
    if[k == N_MEMBER] {
        return 2;
    };
    if[k == N_BIND || k == N_CONST || k == N_STORE || k == N_FIELD || k == N_VARIANT || k == N_TYPEDEF
        || k == N_ERRSET || k == N_FUNC || k == N_OPDECL || k == N_PARAM || k == N_OVER || k == N_NAMEDARG
        || k == N_ATTR || k == N_SYNTAX || k == N_IDENT || k == N_ATNAME || k == N_MODE] {
        return 1;
    };
    return 0;
}

// the slot that holds the operator token of k, or 0
func op_slot[k: i64] return[i64] {
    if[k == N_BINARY || k == N_UNARY] {
        return 1;
    };
    if[k == N_SET || k == N_ASSIGN] {
        return 3;
    };
    return 0;
}

func op_of_token[t: i64, unary: bool] return[Op] {
    if[t == T_EQ || t == 0] { return Op.Assign; };
    if[unary] {
        if[t == T_MINUS] { return Op.Neg; };
        if[t == T_BANG || t == KW_NOT] { return Op.Not; };
        if[t == T_TILDE] { return Op.BitNot; };
    };
    if[t == T_PLUS] { return Op.Add; };
    if[t == T_MINUS] { return Op.Sub; };
    if[t == T_STAR] { return Op.Mul; };
    if[t == T_SLASH] { return Op.Div; };
    if[t == T_PERCENT] { return Op.Rem; };
    if[t == T_CARET] { return Op.Pow; };
    if[t == T_PLUSW] { return Op.AddWrap; };
    if[t == T_MINUSW] { return Op.SubWrap; };
    if[t == T_STARW] { return Op.MulWrap; };
    if[t == T_PLUSS] { return Op.AddSat; };
    if[t == T_MINUSS] { return Op.SubSat; };
    if[t == T_STARS] { return Op.MulSat; };
    if[t == T_EQEQ] { return Op.Eq; };
    if[t == T_NE] { return Op.Ne; };
    if[t == T_LT] { return Op.Lt; };
    if[t == T_LE] { return Op.Le; };
    if[t == T_GT] { return Op.Gt; };
    if[t == T_GE] { return Op.Ge; };
    if[t == T_ANDAND || t == KW_AND] { return Op.And; };
    if[t == T_OROR || t == KW_OR] { return Op.Or; };
    if[t == T_AMP] { return Op.BitAnd; };
    if[t == T_PIPE] { return Op.BitOr; };
    if[t == T_XOR || t == KW_XOR] { return Op.Xor; };
    if[t == T_SHL] { return Op.Shl; };
    if[t == T_SHR] { return Op.Shr; };
    if[t == T_ROTL] { return Op.Rotl; };
    if[t == T_ROTR] { return Op.Rotr; };
    if[t == T_PLUSPLUS] { return Op.Concat; };
    if[t == T_STARSTAR] { return Op.Repeat; };
    if[t == KW_NOT] { return Op.Not; };
    return Op.Other;
}

func call_kind_of[ak: i64] return[CallKind] {
    if[ak == 0] { return CallKind.NotCall; };
    if[ak == AK_CALL] { return CallKind.Call; };
    if[ak == AK_INDEX] { return CallKind.Index; };
    if[ak == AK_INSTANCE] { return CallKind.Instance; };
    if[ak == AK_OPCALL] { return CallKind.OpCall; };
    if[ak == AK_OUT] { return CallKind.Out; };
    if[ak == AK_TYPEAPP] { return CallKind.TypeApp; };
    if[ak == AK_FIELD] { return CallKind.Field; };
    if[ak == AK_CONSTREF] { return CallKind.ConstRef; };
    if[ak == AK_FUNCREF] { return CallKind.FuncRef; };
    if[ak == AK_PRINT] { return CallKind.Print; };
    if[ak == AK_LEN] { return CallKind.Len; };
    if[ak == AK_SIZEOF] { return CallKind.SizeOf; };
    if[ak == AK_VARIANT] { return CallKind.VariantCtor; };
    if[ak == AK_TAG] { return CallKind.Tag; };
    if[ak == AK_MODREF] { return CallKind.ModRef; };
    if[ak == AK_PANIC] { return CallKind.Panic; };
    if[ak == AK_SLICE] { return CallKind.Slice; };
    if[ak == AK_TAKE] { return CallKind.Take; };
    if[ak == AK_SWAP] { return CallKind.Swap; };
    if[ak == AK_OLD] { return CallKind.Old; };
    return CallKind.Other;
}

func type_kind_of[t: i64] return[TypeKind] {
    if[t == TY_ERROR] { return TypeKind.Error; };
    if[t == TY_VOID] { return TypeKind.Void; };
    if[t == TY_BOOL] { return TypeKind.Bool; };
    if[t == TY_INT] { return TypeKind.Int; };
    if[t == TY_CHAR] { return TypeKind.Char; };
    if[t == TY_F32 || t == TY_F64] { return TypeKind.Float; };
    if[t == TY_STR] { return TypeKind.Str; };
    if[t == TY_CSTR] { return TypeKind.CStr; };
    if[t == TY_PTR] { return TypeKind.Ptr; };
    if[t == TY_RAWPTR] { return TypeKind.RawPtr; };
    if[t == TY_ARRAY] { return TypeKind.Array; };
    if[t == TY_SLICE] { return TypeKind.Slice; };
    if[t == TY_STORE] { return TypeKind.Store; };
    if[t == TY_UNION] { return TypeKind.Union; };
    if[t == TY_TUPLE] { return TypeKind.Tuple; };
    if[t == TY_FUNC] { return TypeKind.Func; };
    if[t == TY_CLOSURE] { return TypeKind.Closure; };
    if[t == TY_NULL] { return TypeKind.Null; };
    if[t == TY_ANY] { return TypeKind.Any; };
    if[t == TY_META] { return TypeKind.Meta; };
    return TypeKind.Other;
}

func float_bits[t: i64] return[i64] {
    if[t == TY_F32] {
        return 32;
    };
    return 64;
}

func is_float_kind[t: i64] return[bool] {
    return t == TY_F32 || t == TY_F64;
}

func is_int_kind[t: i64] return[bool] {
    return t == TY_INT;
}

func is_elem_kind[t: i64] return[bool] {
    return t == TY_PTR || t == TY_ARRAY || t == TY_SLICE;
}

func is_array_kind[t: i64] return[bool] {
    return t == TY_ARRAY;
}

func is_store_kind[t: i64] return[bool] {
    return t == TY_STORE || t == TY_UNION;
}

func decl_kind_of[s: i64] return[DeclKind] {
    if[s == SK_FUNC] { return DeclKind.Func; };
    if[s == SK_STORE] { return DeclKind.Store; };
    if[s == SK_CONST] { return DeclKind.Const; };
    if[s == SK_GLOBAL] { return DeclKind.Global; };
    if[s == SK_LOCAL] { return DeclKind.Local; };
    if[s == SK_PARAM] { return DeclKind.Param; };
    if[s == SK_TYPE] { return DeclKind.Type; };
    if[s == SK_NS] { return DeclKind.Module; };
    if[s == SK_OP] { return DeclKind.Op; };
    if[s == SK_FIELD] { return DeclKind.Field; };
    if[s == SK_VARIANT] { return DeclKind.Variant; };
    if[s == SK_ALIAS] { return DeclKind.Alias; };
    if[s == SK_IFACE] { return DeclKind.Interface; };
    return DeclKind.Other;
}

func token_kind_of[t: i64] return[TokenKind] {
    if[t == T_EOF] { return TokenKind.Eof; };
    if[t == T_IDENT] { return TokenKind.Ident; };
    if[t == T_INT] { return TokenKind.Int; };
    if[t == T_FLOAT] { return TokenKind.Float; };
    if[t == T_STR || t == T_RSTR] { return TokenKind.Str; };
    if[t == T_CSTR] { return TokenKind.CStr; };
    if[t == T_CHAR || t == T_BYTE] { return TokenKind.Char; };
    if[t == T_RAWBLOCK] { return TokenKind.RawBlock; };
    if[t == T_ATNAME] { return TokenKind.AtName; };
    if[t >= KW_BASE] { return TokenKind.Keyword; };
    if[t == T_LPAREN] { return TokenKind.LParen; };
    if[t == T_RPAREN] { return TokenKind.RParen; };
    if[t == T_LBRACK] { return TokenKind.LBrack; };
    if[t == T_RBRACK] { return TokenKind.RBrack; };
    if[t == T_LBRACE] { return TokenKind.LBrace; };
    if[t == T_RBRACE] { return TokenKind.RBrace; };
    if[t == T_COMMA] { return TokenKind.Comma; };
    if[t == T_SEMI] { return TokenKind.Semi; };
    if[t == T_COLON] { return TokenKind.Colon; };
    if[t == T_DCOLON] { return TokenKind.DColon; };
    if[t == T_DOT] { return TokenKind.Dot; };
    if[t == T_DOTDOT] { return TokenKind.DotDot; };
    if[t == T_EQ] { return TokenKind.Eq; };
    if[t == T_FATARROW] { return TokenKind.FatArrow; };
    if[t == T_ARROW] { return TokenKind.Arrow; };
    if[t == T_QUESTION] { return TokenKind.Question; };
    if[t == T_HASH] { return TokenKind.Hash; };
    if[t == T_AT] { return TokenKind.At; };
    if[t >= T_PLUS && t <= T_STARS] { return TokenKind.Operator; };
    return TokenKind.Other;
}

// brackets, for span balancing
func is_open_tok[t: i64] return[bool] {
    return t == T_LPAREN || t == T_LBRACK || t == T_LBRACE;
}

func is_close_tok[t: i64] return[bool] {
    return t == T_RPAREN || t == T_RBRACK || t == T_RBRACE;
}

func is_semi_tok[t: i64] return[bool] {
    return t == T_SEMI;
}
