/*
 * zork/rows — the parts of a report below the snippet, as laid-out text:
 *
 *   zork_row[b, gutter, label, text]       `= label: text`, wrapped
 *   zork_code_row[b, gutter, label, text]  the same for code, never wrapped
 *   zork_flow[b, text, indent]             wrapped words from column indent
 *   zork_pad[b, n]                         n spaces
 */

use[ZORK_WIDTH from defs];
use[buf_byte, buf_cstr, buf_mem, byte_of, cstr_addr, cstr_len from rt];

export const LABEL: i64 = 6; // "note: " / "why:  " / "fix:  " / "book: "

const CH_NL: i64    = 10;
const CH_SPACE: i64 = 32;
const CH_COLON: i64 = 58;

// `   = label: text`, the text wrapped at ZORK_WIDTH and continued under itself
export func zork_row[b: i64, gutter: i64, label_text: cstr, text_text: cstr] {
    zork_pad[b, gutter];
    buf_cstr[b, "= "];
    buf_cstr[b, label_text];
    buf_byte[b, CH_COLON];
    // the text starts after the label and at least one space
    mut room: i64 = LABEL;
    if[cstr_len[label_text] +% 2 > room] {
        set room = cstr_len[label_text] +% 2;
    };
    zork_pad[b, room -% cstr_len[label_text] -% 1];
    zork_flow[b, cstr_addr[text_text], gutter +% 2 +% room];
}

// the words of text from column indent on, wrapped at ZORK_WIDTH and continued
// at indent, then a newline
export func zork_flow[b: i64, text: i64, indent: i64] {
    mut column: i64 = indent;
    mut p: i64      = text;
    mut first: i64  = 1;
    limit[byte_of[p] != 0] {
        limit[byte_of[p] == CH_SPACE][p +%= 1] {};
        if[byte_of[p] == 0] {
            break;
        };
        mut end: i64 = p;
        limit[byte_of[end] != 0 && byte_of[end] != CH_SPACE][end +%= 1] {};
        expr len = end -% p;
        if[first == 0 && column +% 1 +% len > ZORK_WIDTH] {
            buf_byte[b, CH_NL];
            zork_pad[b, indent];
            set column = indent;
        } elif[first == 0] {
            buf_byte[b, CH_SPACE];
            set column +%= 1;
        };
        buf_mem[b, p, len];
        set column +%= len;
        set first = 0;
        set p     = end;
    };
    buf_byte[b, CH_NL];
}

// `= try:  code`: corrected code, never wrapped; each '\n' starts a line
// under the first
export func zork_code_row[b: i64, gutter: i64, label_text: cstr, text: i64] {
    zork_pad[b, gutter];
    buf_cstr[b, "= "];
    buf_cstr[b, label_text];
    buf_byte[b, CH_COLON];
    mut room: i64 = LABEL;
    if[cstr_len[label_text] +% 2 > room] {
        set room = cstr_len[label_text] +% 2;
    };
    zork_pad[b, room -% cstr_len[label_text] -% 1];
    expr indent = gutter +% 2 +% room;
    mut p: i64  = text;
    limit[byte_of[p] != 0][p +%= 1] {
        buf_byte[b, byte_of[p]];
        if[byte_of[p] == CH_NL && byte_of[p +% 1] != 0] {
            zork_pad[b, indent];
        };
    };
    buf_byte[b, CH_NL];
}

export func zork_pad[b: i64, n: i64] {
    mut k: i64 = 0;
    limit[k < n][k +%= 1] {
        buf_byte[b, CH_SPACE];
    };
}
