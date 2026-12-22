/*
 * std/syntax/enums — the public enums of std::syntax (docs/internals/sigma-syntax-api.md).
 *
 * These are the contract: variants are added, never renumbered or removed
 * within a major version, and every enum has Other for what a newer compiler
 * makes that an older tool does not know. kinds.sig maps the compiler's N_*,
 * T_*, TY_* and SK_* numbers onto them; nothing outside this package sees
 * those numbers.
 */

// what a node is, folded to the surface language (N_BLOCK and N_BLOCKEXPR
// are both Block, N_SET and N_ASSIGN both Set, ...)
store[enum] Kind {
    Module;
    Use;
    Mode;
    Func;
    OpDecl;
    Param;
    Store;
    Field;
    Variant;
    ErrorSet;
    Const;
    TypeAlias;
    Attr;
    Syntax;
    Comptime;
    Foreign;
    Block;
    UnsafeBlock;
    Bind;
    Set;
    ExprStmt;
    If;
    Limit;
    Over;
    Match;
    Arm;
    Guard;
    Defer;
    Return;
    Break;
    Continue;
    Halt;
    Try;
    Catch;
    Asm;
    AtName;
    Ident;
    Int;
    Float;
    Str;
    CStr;
    Char;
    Bool;
    Null;
    Binary;
    Unary;
    As;
    Addr;
    Deref;
    Member;
    Apply;
    ArrayLit;
    Tuple;
    Range;
    Closure;
    NamedArg;
    Wildcard;
    VariantPattern;
    TypeExpr;
    Other;
    Handle;
    HandlerArm;
    Resume;
}

// what a child is to its parent
store[enum] Role {
    Lhs;
    Rhs;
    Operand;
    Target;
    Value;
    Cond;
    Then;
    Else;
    Body;
    Init;
    Step;
    From;
    To;
    Scrutinee;
    Guard;
    Pattern;
    Handler;
    Callee;
    Object;
    Type;
    Return;
    Lo;
    Hi;
    Alias;
    Constraint;
    // lists (Node.list)
    Args;
    Params;
    Items;
    Stmts;
    Arms;
    Captures;
    Elems;
    Fields;
    Variants;
    Path;
    Generics;
}

// an operator: Binary, Unary, and a compound Set (`set x += 1` is Add)
store[enum] Op {
    NoOp;
    Assign;
    Add;
    Sub;
    Mul;
    Div;
    Rem;
    Pow;
    AddWrap;
    SubWrap;
    MulWrap;
    AddSat;
    SubSat;
    MulSat;
    Neg;
    Eq;
    Ne;
    Lt;
    Le;
    Gt;
    Ge;
    And;
    Or;
    Not;
    BitAnd;
    BitOr;
    Xor;
    Shl;
    Shr;
    Rotl;
    Rotr;
    BitNot;
    Concat;
    Repeat;
    Other;
}

// what a call-shaped node does (Apply, Member)
store[enum] CallKind {
    NotCall;
    Call;
    Index;
    Instance;
    OpCall;
    Out;
    TypeApp;
    Field;
    ConstRef;
    FuncRef;
    Print;
    Len;
    SizeOf;
    VariantCtor;
    Tag;
    ModRef;
    Panic;
    Slice;
    Take;
    Swap;
    Old;
    Other;
}

store[enum] TypeKind {
    NoType;
    Error;
    Void;
    Bool;
    Int;
    Char;
    Float;
    Str;
    CStr;
    Ptr;
    RawPtr;
    Array;
    Slice;
    Store;
    Union;
    Tuple;
    Func;
    Closure;
    Null;
    Any;
    Meta;
    Other;
}

store[enum] DeclKind {
    NoDecl;
    Func;
    Store;
    Const;
    Global;
    Local;
    Param;
    Type;
    Module;
    Op;
    Field;
    Variant;
    Alias;
    Interface;
    Other;
}

store[enum] TokenKind {
    Eof;
    Ident;
    Int;
    Float;
    Str;
    CStr;
    Char;
    RawBlock;
    AtName;
    Keyword;
    LParen;
    RParen;
    LBrack;
    RBrack;
    LBrace;
    RBrace;
    Comma;
    Semi;
    Colon;
    DColon;
    Dot;
    DotDot;
    Eq;
    FatArrow;
    Arrow;
    Question;
    Hash;
    At;
    Operator;
    Other;
}

store[enum] Walk {
    Into;
    Skip;
    Stop;
}

store[enum] Level {
    Error;
    Warning;
    Note;
}
