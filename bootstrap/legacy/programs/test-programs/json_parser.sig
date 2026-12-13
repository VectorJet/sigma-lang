// ═════════════════════════════════════════════════════════════════════════════
// JSON Parser — limit + if/elif/else rewrite
// ═════════════════════════════════════════════════════════════════════════════
//
// Functionally identical to the pred-chain version, rewritten to use
// if/elif/else conditionals inside limit loops now that the parser supports it.
//
// Supported: flat JSON objects  {"key": "value", "n": 42, "flag": true}
// Values:    string, positive integer, true, false, null

use[std.io];
use[json];

// ─── ASCII constants ──────────────────────────────────────────────────────────
const[int][C_SPACE]  = 32;
const[int][C_TAB]    = 9;
const[int][C_NL]     = 10;
const[int][C_CR]     = 13;
const[int][C_DQUOTE] = 34;   // "
const[int][C_COLON]  = 58;   // :
const[int][C_COMMA]  = 44;   // ,
const[int][C_LBRACE] = 123;  // {
const[int][C_RBRACE] = 125;  // }
const[int][C_ZERO]   = 48;   // '0'
const[int][C_NINE]   = 57;   // '9'
const[int][C_TRUE]   = 116;  // 't'
const[int][C_FALSE]  = 102;  // 'f'
const[int][C_NULLC]  = 110;  // 'n'

// ─── JSON machine store ───────────────────────────────────────────────────────
//
// vars:
//   pos   — current byte offset into the input buffer
//   done  — outer key-value loop: 1 = stop, 0 = keep going
//   acc   — integer accumulator (written by parse_num, read by caller)
//   flag  — inner loop sentinel; reused across ops
//
store[json] {
    var[pos];
    var[done];
    var[acc];
    var[flag];

    // skip_ws: advance pos past space / tab / newline / cr
    declare op[skip_ws(buf)] {
        op set[flag] = 0;
        limit[][flag == 0][] {
            expr[c] = deref[buf + pos];
            if[c == C_SPACE] {
                op set[pos] = pos + 1;
            } elif[c == C_TAB] {
                op set[pos] = pos + 1;
            } elif[c == C_NL] {
                op set[pos] = pos + 1;
            } elif[c == C_CR] {
                op set[pos] = pos + 1;
            } else {
                op set[flag] = 1;
            };
        }
    };

    // open_obj: consume '{' — caller already verified the byte
    declare op[open_obj(buf)] {
        op set[pos] = pos + 1;
    };

    // close_obj: if current byte is '}', set done = 1 and consume it
    declare op[close_obj(buf)] {
        expr[c] = deref[buf + pos];
        if[c == C_RBRACE] {
            op set[done] = 1;
            op set[pos]  = pos + 1;
        };
    };

    // colon: consume ':' — caller skips whitespace before calling
    declare op[colon(buf)] {
        expr[c] = deref[buf + pos];
        if[c == C_COLON] {
            op set[pos] = pos + 1;
        };
    };

    // comma: consume ',' if present; harmless if current byte is '}'
    declare op[comma(buf)] {
        expr[c] = deref[buf + pos];
        if[c == C_COMMA] {
            op set[pos] = pos + 1;
        };
    };

    // parse_str: pos must be just after the opening '"'
    // prints each byte until closing '"', then advances past it
    declare op[parse_str(buf)] {
        op set[flag] = 0;
        limit[][flag == 0][] {
            expr[c] = deref[buf + pos];
            if[c == C_DQUOTE] {
                op set[flag] = 1;
                op set[pos]  = pos + 1;
            } else {
                op io.out[byte][c];
                op set[pos] = pos + 1;
            };
        }
    };

    // parse_num: pos must be at the first digit of a positive integer
    // accumulates digits into acc, stops at the first non-digit byte
    declare op[parse_num(buf)] {
        op set[acc]  = 0;
        op set[flag] = 0;
        limit[][flag == 0][] {
            expr[d] = deref[buf + pos];
            if[d >= C_ZERO && d <= C_NINE] {
                op set[acc] = acc * 10 + (d - C_ZERO);
                op set[pos] = pos + 1;
            } else {
                op set[flag] = 1;
            };
        }
    };
}

// ─── parse(buf) ───────────────────────────────────────────────────────────────
// Orchestrates the json store ops to parse one flat JSON object from buf.
// Prints each key: value pair on its own line, bracketed by "object {" / "}".
declare func[parse(buf)] return[void] {

    // Skip any leading whitespace and verify we have '{'
    op json.skip_ws[buf];
    expr[first] = deref[buf + json[pos]];

    if[first == C_LBRACE] {
        op json.open_obj[buf];
        op io.out[str]["object {\n"];

        // ── Key-value pair loop ──────────────────────────────────────────────
        op set[json[done]] = 0;
        limit[][json[done] == 0][] {

            op json.skip_ws[buf];
            op json.close_obj[buf];   // sets done = 1 if we hit '}'

            if[json[done] == 0] {

                // ── Parse key ─────────────────────────────────────────────
                expr[c_key] = deref[buf + json[pos]];
                if[c_key == C_DQUOTE] {
                    op set[json[pos]] = json[pos] + 1;   // skip opening '"'
                    op io.out[str]["  "];
                    op json.parse_str[buf];
                };

                // ── Consume ':' ───────────────────────────────────────────
                op json.skip_ws[buf];
                op json.colon[buf];
                op io.out[str][": "];

                // ── Parse value ───────────────────────────────────────────
                op json.skip_ws[buf];
                expr[c_val] = deref[buf + json[pos]];

                if[c_val == C_DQUOTE] {
                    // string
                    op set[json[pos]] = json[pos] + 1;   // skip opening '"'
                    op json.parse_str[buf];
                } elif[c_val >= C_ZERO && c_val <= C_NINE] {
                    // positive integer
                    op json.parse_num[buf];
                    op io.out[int][json[acc]];
                } elif[c_val == C_TRUE] {
                    op io.out[str]["true"];
                    op set[json[pos]] = json[pos] + 4;
                } elif[c_val == C_FALSE] {
                    op io.out[str]["false"];
                    op set[json[pos]] = json[pos] + 5;
                } elif[c_val == C_NULLC] {
                    op io.out[str]["null"];
                    op set[json[pos]] = json[pos] + 4;
                };

                op io.out[str]["\n"];

                // ── Consume ',' or detect '}' ─────────────────────────────
                op json.skip_ws[buf];
                op json.comma[buf];
                op json.close_obj[buf];   // catches trailing '}' with no comma
            };
        }

        op io.out[str]["}\n"];
    } else {
        op io.out[str]["error: expected '{'\n"];
    };
}

// ─── main ─────────────────────────────────────────────────────────────────────
declare func[main]() return[void] {
    vec[byte][input] size[4096];
    expr[bp] = addr[input];
    eval io.in[bp, 4095];
    eval parse[bp];
}
