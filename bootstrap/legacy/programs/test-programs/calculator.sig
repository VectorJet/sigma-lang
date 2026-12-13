// ═════════════════════════════════════════════════════════════════════════════
// Calculator — reads two integers and an operator (+, -, *, /) from stdin
// and prints the result.
//
// Input format (three lines):
//   Line 1: first number  (e.g. "42")
//   Line 2: operator      (e.g. "+")
//   Line 3: second number (e.g. "7")
//
// Demonstrates two store patterns:
//
//   store[arith]      — global op store with arithmetic declare ops.
//                       Each op writes to arith[result]; read it back
//                       with expr[x] = arith[result].
//                       Dispatched as:  op arith.add[a, b]
//
//   store[parse_state] — instance store for parser cursor state.
//                       Instantiated with parse_state[idx=0, ...].
//                       Fields accessed via typed-param p[parse_state]:
//                         read:  expr[x] = p.field
//                         write: op set[p.field] = val
// ═════════════════════════════════════════════════════════════════════════════

use[std.io];
use[arith];

// ─── ASCII constants ─────────────────────────────────────────────────────────
const[int][C_ZERO]  = 48;   // '0'
const[int][C_NINE]  = 57;   // '9'
const[int][C_MINUS] = 45;   // '-'
const[int][C_PLUS]  = 43;   // '+'
const[int][C_STAR]  = 42;   // '*'
const[int][C_SLASH] = 47;   // '/'

// ─── Arithmetic op store ──────────────────────────────────────────────────────
// Defines the four basic operations as declare ops.
// Each op writes its answer into arith[result].
// After dispatching, read the answer with:  expr[x] = arith[result]
//
// Usage:
//   op arith.add[a, b];      expr[r] = arith[result];
//   op arith.sub[a, b];      expr[r] = arith[result];
//   op arith.mul[a, b];      expr[r] = arith[result];
//   op arith.divd[a, b];     expr[r] = arith[result];
store[arith] {
    var[result];   // output slot — written by every op, read back by caller

    declare op[add(a, b)] {
        op set[result] = a + b;
    };

    declare op[sub(a, b)] {
        op set[result] = a - b;
    };

    declare op[mul(a, b)] {
        op set[result] = a * b;
    };

    // Named 'divd' to avoid any potential clash with the assembly mnemonic 'div'
    declare op[divd(a, b)] {
        op set[result] = a / b;
    };
}

// ─── Parser state store ───────────────────────────────────────────────────────
// Holds cursor state for one atoi parse pass.
// Instantiated per-number and passed to typed-param functions.
//
//   idx   — current read position in the input buffer
//   neg   — 1 if a leading '-' was found, 0 otherwise
//   value — accumulated integer so far
//   done  — 1 when a non-digit byte is seen (stops the loop)
store[parse_state] {
    var[idx];
    var[neg];
    var[value];
    var[done];
}

// ─── parse_int(p, buf) ────────────────────────────────────────────────────────
// Walks buf starting at p.idx, recognising an optional leading '-' then digits.
// Leaves the final signed integer in p.value.
declare func[parse_int(p[parse_state], buf)] return[void] {
    // Optional leading '-'
    expr[first] = deref[buf + p.idx];
    pred[bool][first == C_MINUS] -> {
        op set[p.neg] = 1;
        op set[p.idx] = p.idx + 1;
    }

    // Digit loop — stop on first non-digit byte (null, newline, etc.)
    limit[][p.done == 0][] {
        expr[ch] = deref[buf + p.idx];
        pred[bool][ch >= C_ZERO] -> {
            pred[bool][ch <= C_NINE] -> {
                op set[p.value] = p.value * 10 + (ch - C_ZERO);
                op set[p.idx]   = p.idx + 1;
            }
            pred[bool][ch > C_NINE] -> {
                op set[p.done] = 1;
            }
        }
        pred[bool][ch < C_ZERO] -> {
            op set[p.done] = 1;
        }
    }

    // Apply sign
    pred[bool][p.neg == 1] -> {
        op set[p.value] = 0 - p.value;
    }
}

// ─── get_value(p) — return the parsed integer ─────────────────────────────────
declare func[get_value(p[parse_state])] return[num] {
    p.value
}

// ─── main ────────────────────────────────────────────────────────────────────
declare func[main]() return[void] {

    // Line buffers
    vec[byte][a_line]  size[64];
    vec[byte][op_line] size[8];
    vec[byte][b_line]  size[64];
    expr[ap]  = addr[a_line];
    expr[opp] = addr[op_line];
    expr[bp]  = addr[b_line];

    op io.out[str]["Enter first number: "];
    eval io.readln[ap, 63];

    op io.out[str]["Enter operator (+, -, *, /): "];
    eval io.readln[opp, 7];

    op io.out[str]["Enter second number: "];
    eval io.readln[bp, 63];

    // ── Parse both numbers into parse_state instances ─────────────────────
    expr[ps_a] = parse_state[idx = 0, neg = 0, value = 0, done = 0];
    eval parse_int[ps_a, ap];
    expr[a] = get_value[ps_a];

    expr[ps_b] = parse_state[idx = 0, neg = 0, value = 0, done = 0];
    eval parse_int[ps_b, bp];
    expr[b] = get_value[ps_b];

    // ── Dispatch to arith store op, read result back ───────────────────────
    expr[opc] = deref[opp];

    if[opc == C_PLUS] {
        op arith.add[a, b];
        op io.out[str]["Result: "];
        op io.out[int][arith[result]];
        op io.out[str]["\n"];
    } elif[opc == C_MINUS] {
        op arith.sub[a, b];
        op io.out[str]["Result: "];
        op io.out[int][arith[result]];
        op io.out[str]["\n"];
    } elif[opc == C_STAR] {
        op arith.mul[a, b];
        op io.out[str]["Result: "];
        op io.out[int][arith[result]];
        op io.out[str]["\n"];
    } elif[opc == C_SLASH] {
        if[b == 0] {
            op io.out[str]["Error: division by zero\n"];
        } else {
            op arith.divd[a, b];
            op io.out[str]["Result: "];
            op io.out[int][arith[result]];
            op io.out[str]["\n"];
        };
    } else {
        op io.out[str]["Error: unknown operator\n"];
    };
}
