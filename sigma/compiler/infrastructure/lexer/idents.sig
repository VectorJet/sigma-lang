/*
 * compiler/infrastructure/lexer/idents.sig — identifiers and the non-ASCII
 * characters between tokens (book 28.7).
 *
 *   lex_ident[p, se]     -> one past the identifier starting at p
 *   lex_non_ascii[p, se] -> one past the non-ASCII character at p, which starts
 *                           no token (lex_source tried identifiers and
 *                           operators first); always reports why
 *
 * Identifiers follow Unicode UAX #31: XID_Start or _ first, XID_Continue after
 * (unicode/xid.txt). ASCII takes the fast path. Characters that would make the
 * source read differently from what it is are errors wherever code is:
 *
 *   L016  a character that cannot be part of an identifier (an emoji, a symbol,
 *         a combining mark at the start)
 *   L017  an invisible or space-like character (zero-width space, no-break
 *         space, a byte order mark past the start, a bidirectional control)
 */

use[buf_byte, buf_cstr, buf_cstr_copy, buf_new, byte_at, byte_of, cstr_addr, cstr_at from rt];
use[zork_note, zork_what from sigma::zork::context];
use[
    is_ident_char,
    is_ident_start,
    lex_classes,
    lex_error_at,
    lex_error_span,
    from sigma::compiler::infrastructure::lexer::scanner
];
use[lex_cp_label, lex_cp_name, lex_trouble, lex_utf8_cp, lex_xid from sigma::compiler::infrastructure::lexer::unicode];
use[lex_seq_len from sigma::compiler::infrastructure::lexer::quoted];

const XID_CONTINUE: i64  = 1;
const XID_START: i64     = 2;
const CP_SPACE_LIKE: i64 = 1;
const CP_INVISIBLE: i64  = 2;
const CP_BIDI: i64       = 3;
const CL_CHAR: i64       = 2; // the byte classes (lexer/scanner)

// may the code point at p start an identifier?
export func lex_ident_start_at[p: i64, se: i64] return[i64] {
    expr c = byte_of[p];
    if[c < 128] {
        return is_ident_start[c];
    };
    if[lex_xid[lex_utf8_cp[p]] == XID_START && lex_trouble[lex_utf8_cp[p]] == 0] {
        return 1;
    };
    return 0;
}

export func lex_ident[p: i64, se: i64] return[i64] {
    // ASCII letters, digits and _: one table lookup per byte
    expr classes = lex_classes[];
    mut q: i64   = p;
    mut c: i64   = 0;
    @unsafe {
        limit[q < se][q +%= 1] {
            set c = deref[bitcast[q, rawptr], u8] as i64;
            if[(byte_at[classes, c] & CL_CHAR) == 0] {
                break;
            };
        };
    };
    if[q < se && c >= 128] {
        return lex_ident_unicode[q, se];
    };
    return q;
}

// the rest of an identifier from q, where a non-ASCII character is
export func lex_ident_unicode[q0: i64, se: i64] return[i64] {
    mut q: i64 = q0;
    limit[q < se] {
        expr c = byte_of[q];
        if[c < 128] {
            if[is_ident_char[c] == 0] {
                break;
            };
            set q +%= 1;
            continue;
        };
        expr cp  = lex_utf8_cp[q];
        expr len = lex_seq_len[q, se];
        if[lex_trouble[cp] != 0] {
            // inside a name: report it, and keep the name in one piece
            lex_trouble_error[q, len, cp];
            set q +%= len;
            continue;
        };
        if[lex_xid[cp] == 0] {
            break;
        };
        set q +%= len;
    };
    return q;
}

// L017 for the troublesome code point at q (len bytes)
export func lex_trouble_error[q: i64, len: i64, cp: i64] {
    expr t = lex_trouble[cp];
    expr b = buf_new[96];
    if[t == CP_SPACE_LIKE] {
        buf_cstr[b, "Character that looks like a space: "];
        zork_note["Only the ordinary space (U+0020), tab and line breaks separate tokens."];
    } elif[t == CP_BIDI] {
        buf_cstr[b, "Bidirectional control in code: "];
        zork_note["It reorders how the text around it is displayed, so the code reads differently from what it is."];
    } else {
        buf_cstr[b, "Invisible character: "];
    };
    lex_cp_label[b, cp];
    expr name = lex_cp_name[cp];
    if[cstr_addr[name] != 0] {
        buf_cstr[b, " ("];
        buf_cstr[b, name];
        buf_byte[b, 41];
    };
    zork_what[name];
    lex_error_at["L017", cstr_at[buf_cstr_copy[b]], q];
}

export func lex_non_ascii[p: i64, se: i64] return[i64] {
    expr cp  = lex_utf8_cp[p];
    expr len = lex_seq_len[p, se];
    if[lex_trouble[cp] != 0] {
        lex_trouble_error[p, len, cp];
        return p +% len;
    };
    expr b = buf_new[64];
    buf_cstr[b, "Character "];
    lex_cp_label[b, cp];
    if[lex_xid[cp] == XID_CONTINUE] {
        buf_cstr[b, " cannot start an identifier"];
        zork_what["can only continue an identifier, not start one"];
    } else {
        buf_cstr[b, " cannot be part of an identifier"];
    };
    lex_error_span["L016", cstr_at[buf_cstr_copy[b]], p, p +% len];
    return p +% len;
}
