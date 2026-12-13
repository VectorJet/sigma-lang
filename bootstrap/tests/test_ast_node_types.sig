// ═════════════════════════════════════════════════════════════════════════════
// AST Node Type System — Sigma Arena Allocator Design
// ═════════════════════════════════════════════════════════════════════════════
//
// Each AST node is a contiguous range of qword slots in a vec[int] pool.
// The pool acts as a flat memory arena — no malloc/free, just bump allocation.
//
// Universal convention for all node types:
//   pool[node]      = node_type   (AST_* constant, always slot 0)
//   pool[node + 1]  = first data field
//   pool[node + 2]  = second data field
//   pool[node + N]  = Nth data field
//
// Child nodes are stored as integer indices into the pool (NOT raw memory
// addresses). This gives bounds-checked access for free via vec[int] indexing,
// exactly like Zig's slot-map or Jai's arena allocator pattern.
//
// ─── Node Layouts (in qword slots, mapped from sigma/ast.s) ────────────────
//
// LEAF NODES (no children):
// ┌──────────────────────────────────────────────────────────────────────┐
// │ AST_INT_LIT:     [type=22, value]              → 2 slots             │
// │ AST_BOOL_LIT:    [type=24, value]              → 2 slots             │
// │ AST_NULL_LIT:    [type=41]                     → 1 slot              │
// │ AST_IDENTIFIER:  [type=25, name_slot]          → 2 slots             │
// │ AST_STRING_LIT:  [type=23, str_slot, str_len]  → 3 slots             │
// └──────────────────────────────────────────────────────────────────────┘
//
// UNARY NODES (one child):
// ┌──────────────────────────────────────────────────────────────────────┐
// │ AST_UNARY_EXPR:  [type=21, op_type, operand_idx]                    │
// │   op_type: TT_MINUS(71), TT_PLUS(70), etc.                         │
// │   → 3 slots                                                         │
// │ AST_DEREF_EXPR:  [type=34, target_idx]        → 2 slots             │
// │ AST_ADDR_EXPR:   [type=33, target_idx]        → 2 slots             │
// └──────────────────────────────────────────────────────────────────────┘
//
// BINARY NODES (two children):
// ┌──────────────────────────────────────────────────────────────────────┐
// │ AST_BINARY_EXPR: [type=20, op_type, left_idx, right_idx]            │
// │   op_type: TT_PLUS(70), TT_STAR(72), TT_EQEQ(77), TT_LT(79), etc.  │
// │   → 4 slots                                                         │
// │ AST_MEMBER_ACCESS:[type=26, base_idx, args_slot, args_count]        │
// │   → 4 slots                                                         │
// └──────────────────────────────────────────────────────────────────────┘
//
// STATEMENT NODES (variable slots, used in function bodies):
// ┌──────────────────────────────────────────────────────────────────────┐
// │ AST_OP_STMT:     [type=7,  ns_slot, name_slot, type_arg, args...]   │
// │ AST_EVAL_STMT:   [type=8,  flags+type_arg, ns_slot, name_slot, ...] │
// │ AST_LIMIT_STMT:  [type=9,  init, body_ptr+count, cond, step]        │
// │ AST_PRED_ARM:    [type=11, flags+name, guard, body_ptr, count]      │
// │ AST_EXPR_BIND:   [type=6,  name_slot, value_idx]    → 3 slots       │
// │ AST_OP_SET_STMT: [type=36, target_idx, value_idx]   → 3 slots       │
// │ AST_RETURN_STMT: [type=38, value_idx]               → 2 slots       │
// │ AST_IMPLICIT_RET:[type=39, value_idx]               → 2 slots       │
// └──────────────────────────────────────────────────────────────────────┘
//
// DECLARATION NODES (top-level):
// ┌──────────────────────────────────────────────────────────────────────┐
// │ AST_PROGRAM:   [type=1, body_slot, body_count]       → 3 slots      │
// │ AST_USE_DECL:  [type=2, path_slot, count, alias]     → 4 slots      │
// │ AST_FUNC_DECL: [type=4, name, params, count, ret, body, cnt, rec]   │
// │   → 8 slots                                                         │
// │ AST_OP_DECL:   [type=5, name, params, count, body, cnt] → 6 slots  │
// │ AST_CONST_BIND:[type=12, type_slot, name_slot, val]   → 4 slots     │
// │ AST_VEC_DECL:  [type=35, elem_type, name, size]       → 4 slots     │
// └──────────────────────────────────────────────────────────────────────┘
//
// ─── Op Type Constants (from lexer, TT_* values) ─────────────────────────
//   TT_PLUS   = 70    (+)
//   TT_MINUS  = 71    (-)
//   TT_STAR   = 72    (*)
//   TT_SLASH  = 73    (/)
//   TT_EQEQ   = 77    (==)
//   TT_LT     = 79    (<)
//   TT_GT     = 80    (>)
// expect-out-raw: 22\n3\n22\n5\n20\n70\n1\n3\n21\n71\n9\n24\n1\n41\n17\n

use[std.io];

// ─── AST Node Type Constants ────────────────────────────────────────────
const[int][AST_BINARY_EXPR]   = 20;
const[int][AST_UNARY_EXPR]    = 21;
const[int][AST_INT_LIT]       = 22;
const[int][AST_STRING_LIT]    = 23;
const[int][AST_BOOL_LIT]      = 24;
const[int][AST_IDENTIFIER]    = 25;
const[int][AST_NULL_LIT]      = 41;

// ─── Operator Constants ─────────────────────────────────────────────────
const[int][TT_PLUS]  = 70;
const[int][TT_MINUS] = 71;
const[int][TT_STAR]  = 72;
const[int][TT_SLASH] = 73;
const[int][TT_EQEQ]  = 77;
const[int][TT_LT]    = 79;

// ─── Node Slot Counts ───────────────────────────────────────────────────
const[int][SLOTS_INT_LIT]     = 2;  // [type, value]
const[int][SLOTS_BOOL_LIT]    = 2;  // [type, value]
const[int][SLOTS_NULL_LIT]    = 1;  // [type]
const[int][SLOTS_UNARY_EXPR]  = 3;  // [type, op_type, operand_idx]
const[int][SLOTS_BINARY_EXPR] = 4;  // [type, op_type, left_idx, right_idx]

declare func[main]() return[void] {
    // Arena: vec[int] pool — each slot = 1 qword
    vec[int][pool] size[200];
    op set[pool[0]] = 1;              // bump allocator: next free slot

    // ═══════════════════════════════════════════════════════════════════
    // 1. Build leaf: int_lit(3)
    //    slot layout: [AST_INT_LIT=22, value=3]
    // ═══════════════════════════════════════════════════════════════════
    expr[n3] = pool[0];
    op set[pool[0]] = pool[0] + SLOTS_INT_LIT;
    op set[pool[n3]] = AST_INT_LIT;
    op set[pool[n3 + 1]] = 3;

    // ═══════════════════════════════════════════════════════════════════
    // 2. Build leaf: int_lit(5)
    //    slot layout: [AST_INT_LIT=22, value=5]
    // ═══════════════════════════════════════════════════════════════════
    expr[n5] = pool[0];
    op set[pool[0]] = pool[0] + SLOTS_INT_LIT;
    op set[pool[n5]] = AST_INT_LIT;
    op set[pool[n5 + 1]] = 5;

    // ═══════════════════════════════════════════════════════════════════
    // 3. Build binary: 3 + 5  →  BINARY_EXPR(PLUS, n3, n5)
    //    slot layout: [type=20, op=70, left_idx, right_idx]
    // ═══════════════════════════════════════════════════════════════════
    expr[plus] = pool[0];
    op set[pool[0]] = pool[0] + SLOTS_BINARY_EXPR;
    op set[pool[plus]] = AST_BINARY_EXPR;
    op set[pool[plus + 1]] = TT_PLUS;
    op set[pool[plus + 2]] = n3;
    op set[pool[plus + 3]] = n5;

    // ═══════════════════════════════════════════════════════════════════
    // 4. Build leaf: int_lit(42)
    // ═══════════════════════════════════════════════════════════════════
    expr[n42] = pool[0];
    op set[pool[0]] = pool[0] + SLOTS_INT_LIT;
    op set[pool[n42]] = AST_INT_LIT;
    op set[pool[n42 + 1]] = 42;

    // ═══════════════════════════════════════════════════════════════════
    // 5. Build unary: -42  →  UNARY_EXPR(MINUS, n42)
    //    slot layout: [type=21, op=71, operand_idx]
    // ═══════════════════════════════════════════════════════════════════
    expr[neg] = pool[0];
    op set[pool[0]] = pool[0] + SLOTS_UNARY_EXPR;
    op set[pool[neg]] = AST_UNARY_EXPR;
    op set[pool[neg + 1]] = TT_MINUS;
    op set[pool[neg + 2]] = n42;

    // ═══════════════════════════════════════════════════════════════════
    // 6. Build leaf: bool_lit(true)  →  [type=24, value=1]
    // ═══════════════════════════════════════════════════════════════════
    expr[btrue] = pool[0];
    op set[pool[0]] = pool[0] + SLOTS_BOOL_LIT;
    op set[pool[btrue]] = AST_BOOL_LIT;
    op set[pool[btrue + 1]] = 1;

    // ═══════════════════════════════════════════════════════════════════
    // 7. Build leaf: null_lit  →  [type=41]
    // ═══════════════════════════════════════════════════════════════════
    expr[nl] = pool[0];
    op set[pool[0]] = pool[0] + SLOTS_NULL_LIT;
    op set[pool[nl]] = AST_NULL_LIT;

    // ═══════════════════════════════════════════════════════════════════
    // 8. Verify everything by reading back from the pool
    // ═══════════════════════════════════════════════════════════════════

    // ── int_lit(3): type=22, value=3 ──
    op io.out[int][pool[n3]];
    op io.out[str]["\n"];
    op io.out[int][pool[n3 + 1]];
    op io.out[str]["\n"];

    // ── int_lit(5): type=22, value=5 ──
    op io.out[int][pool[n5]];
    op io.out[str]["\n"];
    op io.out[int][pool[n5 + 1]];
    op io.out[str]["\n"];

    // ── binary(+, n3, n5): type=20, op=70, left=n3(1), right=n5(3) ──
    op io.out[int][pool[plus]];
    op io.out[str]["\n"];
    op io.out[int][pool[plus + 1]];
    op io.out[str]["\n"];
    op io.out[int][pool[plus + 2]];
    op io.out[str]["\n"];
    op io.out[int][pool[plus + 3]];
    op io.out[str]["\n"];

    // ── unary(-, n42): type=21, op=71, operand=n42(9) ──
    op io.out[int][pool[neg]];
    op io.out[str]["\n"];
    op io.out[int][pool[neg + 1]];
    op io.out[str]["\n"];
    op io.out[int][pool[neg + 2]];
    op io.out[str]["\n"];

    // ── bool_lit(true): type=24, value=1 ──
    op io.out[int][pool[btrue]];
    op io.out[str]["\n"];
    op io.out[int][pool[btrue + 1]];
    op io.out[str]["\n"];

    // ── null_lit: type=41 ──
    op io.out[int][pool[nl]];
    op io.out[str]["\n"];

    // ── Final allocation count ──
    op io.out[int][pool[0]];
    op io.out[str]["\n"];
}
