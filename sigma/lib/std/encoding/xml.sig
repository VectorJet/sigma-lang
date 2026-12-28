/*
 * std/encoding/xml — XML 1.0 (fifth edition) into a document tree.
 *
 *   mut d = document::document_new[a];
 *   match xml::parse[d, text, a] {
 *       Ok[root] => { d.text_of[d.path[root, "catalog.book.@id"]] ... },
 *       Err[e] => { document::describe[d.err_code] at d.err_offset },
 *   };
 *
 * A non-validating, well-formedness-checking parser for UTF-8 input. The
 * tree uses the common attribute/text convention, so `get` and `path`
 * work on it:
 *
 *   root          a TABLE holding the root element under its name
 *   element       a TABLE; its children in document order are
 *     "@name"       a STRING per attribute (value normalised)
 *     "#text"       a STRING per run of character data (entities, character
 *                   references and CDATA resolved; whitespace-only runs dropped)
 *     "name"        a TABLE per child element
 *
 * Comments, processing instructions and the DOCTYPE are checked and
 * dropped. The internal DTD subset is parsed: general entities declared
 * there are expanded (markup in replacement text included), with a depth
 * and size limit against recursive and exponential entities. External
 * entities and the external subset are never loaded. Checked with the W3C
 * XML conformance suite (build/external/formats/xmlconf).
 */

mode[functional];

use[std::core::strings];
use[std::alloc::allocator];
use[vector_new from std::collections::vector];
use[std::collections::vector];
use[std::core::errors];
use[std::io::writer];
use[std::encoding::document];
use[std::encoding::json];

const NONE: i64 = 0 - 1;

// replacement text larger than this (all expansions together) is refused
const MAX_EXPANSION: i64    = 1048576;
const MAX_ENTITY_DEPTH: i64 = 16;

store state {
    // internal general entities: (name off, name len, value off, value len,
    // external) in `ents`, names and values in `text`
    mut ents: vector::vector[i64];
    mut text: vector::vector[u8];
    // an external subset or parameter-entity reference makes undeclared
    // entities unknowable (not an error unless standalone="yes")
    mut unknowable: bool;
    mut standalone: bool;
    mut expanded:   i64;
    mut edepth:     i64;
    // the current #text run: pool start, or NONE
    mut run: i64;
}

// ---- characters ------------------------------------------------------------------------------

private func is_char[cp: i64] return[bool] {
    return cp == 9 || cp == 10 || cp == 13 || (cp >= 0x20 && cp <= 0xD7FF) || (cp >= 0xE000 && cp <= 0xFFFD) || (cp >= 0x10000 && cp <= 0x10FFFF);
}

private func is_s[c: u8] return[bool] {
    return c == 32 || c == 9 || c == 10 || c == 13;
}

private func name_start[cp: i64] return[bool] {
    return cp == 58 || (cp >= 65 && cp <= 90) || cp == 95 || (cp >= 97 && cp <= 122) ||
        (cp >= 0xC0 && cp <= 0xD6) || (cp >= 0xD8 && cp <= 0xF6) || (cp >= 0xF8 && cp <= 0x2FF) ||
        (cp >= 0x370 && cp <= 0x37D) || (cp >= 0x37F && cp <= 0x1FFF) || (cp >= 0x200C && cp <= 0x200D) ||
        (cp >= 0x2070 && cp <= 0x218F) || (cp >= 0x2C00 && cp <= 0x2FEF) || (cp >= 0x3001 && cp <= 0xD7FF) ||
        (cp >= 0xF900 && cp <= 0xFDCF) || (cp >= 0xFDF0 && cp <= 0xFFFD) || (cp >= 0x10000 && cp <= 0xEFFFF);
}

private func name_char[cp: i64] return[bool] {
    return name_start[cp] || cp == 45 || cp == 46 || (cp >= 48 && cp <= 57) || cp == 0xB7 ||
        (cp >= 0x300 && cp <= 0x36F) || (cp >= 0x203F && cp <= 0x2040);
}

// the end of the Name at src[i], or i when there is none
private func name_end[src: str, i: i64] return[i64] {
    expr n = src.len as i64;
    mut p  = i;
    limit[p < n] {
        expr cp = document::utf8_decode[src, p];
        if[cp < 0] {
            return p;
        };
        if[p == i && !name_start[cp]] {
            return i;
        };
        if[p > i && !name_char[cp]] {
            return p;
        };
        set p += document::utf8_len_at[src, p];
    };
    return p;
}

private func skip_s[src: str, c: document::cursor] return[bool] {
    expr n = src.len as i64;
    expr p = c.pos;
    limit[c.pos < n && is_s[src[c.pos]]][c.pos += 1] {};
    return c.pos > p;
}

private func at[src: str, i: i64, lit: str] return[bool] {
    expr k = lit.len as i64;
    return i + k <= src.len as i64 && strings::equal[src[i until i + k], lit];
}

// a valid XML character at the cursor: its byte length (fails otherwise)
private func char_at[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr cp = document::utf8_decode[src, c.pos];
    if[cp < 0] {
        return d.fail[document::E_UTF8, c.pos];
    };
    if[!is_char[cp]] {
        return d.fail[document::E_CONTROL, c.pos];
    };
    return Ok[document::utf8_len_at[src, c.pos]];
}

// ---- text runs -------------------------------------------------------------------------------

private func run_open[d: document::document, st: state] {
    if[st.run == NONE] {
        set st.run = d.mark[];
    };
}

// end the current #text run: a node under el unless it is all whitespace
private func run_close[d: inout document::document, st: state, el: i64] return[i64!document::FormatError] {
    if[st.run == NONE] {
        return Ok[0];
    };
    expr start = st.run;
    set st.run = NONE;
    expr len   = d.mark[] - start;
    expr s     = d.pool_str[start, len];
    mut blank  = true;
    over[i = 0 until s.len] {
        if[!is_s[s[i]]] {
            set blank = false;
        };
    };
    if[blank || el == NONE] {
        return Ok[0];
    };
    expr t = d.add[document::STRING, start, len]?;
    d.put_key[el, "#text", t]?;
    return Ok[t];
}

// one source character into the pool, line ends normalised to LF
private func copy_char[d: inout document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n  = src.len as i64;
    expr ch = src[c.pos];
    if[ch == 13] {
        d.push_byte[10]?;
        set c.pos += 1;
        if[c.pos < n && src[c.pos] == 10] {
            set c.pos += 1;
        };
        return Ok[0];
    };
    expr k = char_at[d, src, c]?;
    over[j = 0 until k] {
        d.push_byte[src[c.pos + j]]?;
    };
    set c.pos += k;
    return Ok[0];
}

// ---- references ------------------------------------------------------------------------------

// &#N; or &#xH; at the cursor: its code point
private func char_ref[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n     = src.len as i64;
    expr start = c.pos;
    set c.pos += 2;
    mut radix: i64 = 10;
    if[c.pos < n && src[c.pos] == 120] {
        set radix = 16;
        set c.pos += 1;
    };
    mut v: i64      = 0;
    mut digits: i64 = 0;
    limit[c.pos < n && src[c.pos] != 59][c.pos += 1] {
        expr h = document::hex_value[src[c.pos]];
        if[h < 0 || h >= radix] {
            return d.fail[document::E_ESCAPE, start];
        };
        if[v < 0x110000] {
            set v = v * radix + h;
        };
        set digits += 1;
    };
    if[c.pos >= n || digits == 0 || !is_char[v]] {
        return d.fail[document::E_ESCAPE, start];
    };
    set c.pos += 1;
    return Ok[v];
}

private func find_entity[st: state, name: str] return[i64] {
    mut i: i64 = 0;
    limit[i < st.ents.count[]][i += 5] {
        expr off = st.ents.get[i];
        expr len = st.ents.get[i + 1];
        if[len == name.len as i64] {
            mut same = true;
            over[j = 0 until len] {
                if[st.text.get[off + j] != name[j]] {
                    set same = false;
                };
            };
            if[same] {
                return i;
            };
        };
    };
    return NONE;
}

private func predefined[name: str] return[i64] {
    if[strings::equal[name, "lt"]] { return 60; };
    if[strings::equal[name, "gt"]] { return 62; };
    if[strings::equal[name, "amp"]] { return 38; };
    if[strings::equal[name, "apos"]] { return 39; };
    if[strings::equal[name, "quot"]] { return 34; };
    return NONE;
}

// the replacement text of entity record i (valid while no entity is declared)
private func entity_value[st: state, i: i64] return[str] {
    @unsafe {
        expr len = st.ents.get[i + 3];
        if[len == 0] {
            return "";
        };
        return view[bitcast[st.text.data + st.ents.get[i + 2], ptr[u8]], len] as str;
    };
}

// ---- attribute values ------------------------------------------------------------------------

// an attribute value's text (normalised) appended to the pool
private func att_text[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    quote: u8,
    in_entity: bool,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    limit {
        if[c.pos >= n] {
            if[in_entity] {
                return Ok[0];
            };
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        expr ch = src[c.pos];
        if[ch == quote && !in_entity] {
            set c.pos += 1;
            return Ok[0];
        };
        if[ch == 60] {
            return d.fail[document::E_CHAR, c.pos];
        };
        if[ch == 38] {
            if[c.pos + 1 < n && src[c.pos + 1] == 35] {
                expr cp = char_ref[d, src, c]?;
                d.push_utf8[cp]?;
            } else {
                expr start = c.pos;
                expr ne    = name_end[src, c.pos + 1];
                if[ne == c.pos + 1 || ne >= n || src[ne] != 59] {
                    return d.fail[document::E_ESCAPE, start];
                };
                expr name = src[c.pos + 1 until ne];
                set c.pos = ne + 1;
                expr pre  = predefined[name];
                if[pre >= 0] {
                    d.push_byte[pre as u8]?;
                } else {
                    expr e = find_entity[st, name];
                    if[e == NONE] {
                        if[!st.unknowable || st.standalone] {
                            return d.fail[document::E_ALIAS, start];
                        };
                    } else {
                        if[st.ents.get[e + 4] != 0] {
                            // external entities may not appear in attribute values
                            return d.fail[document::E_ALIAS, start];
                        };
                        expand_into_att[d, st, e, start]?;
                    };
                };
            };
        } else if[is_s[ch]] {
            // whitespace normalises to a space (CR LF is one)
            d.push_byte[32]?;
            if[ch == 13 && c.pos + 1 < n && src[c.pos + 1] == 10] {
                set c.pos += 1;
            };
            set c.pos += 1;
        } else {
            expr k = char_at[d, src, c]?;
            over[j = 0 until k] {
                d.push_byte[src[c.pos + j]]?;
            };
            set c.pos += k;
        };
    };
    return Ok[0];
}

private func expand_guard[d: document::document, st: state, e: i64, at: i64] return[i64!document::FormatError] {
    if[st.edepth >= MAX_ENTITY_DEPTH] {
        return d.fail[document::E_DEPTH, at];
    };
    set st.expanded += st.ents.get[e + 3];
    if[st.expanded > MAX_EXPANSION] {
        return d.fail[document::E_DEPTH, at];
    };
    return Ok[0];
}

private func expand_into_att[
    d: inout document::document,
    st: state,
    e: i64,
    at: i64,
] return[i64!document::FormatError] {
    expand_guard[d, st, e, at]?;
    // a self-referencing entity is caught by the depth limit
    set st.edepth += 1;
    mut ec = document::cursor_new[];
    expr r = att_text[d, entity_value[st, e], ec, st, 0, true];
    set st.edepth -= 1;
    r?;
    return Ok[0];
}

// ---- markup ----------------------------------------------------------------------------------

// <!-- ... --> (cursor on '<')
private func comment[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n     = src.len as i64;
    expr start = c.pos;
    set c.pos += 4;
    limit {
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, start];
        };
        if[src[c.pos] == 45 && c.pos + 1 < n && src[c.pos + 1] == 45] {
            if[c.pos + 2 < n && src[c.pos + 2] == 62] {
                set c.pos += 3;
                return Ok[0];
            };
            return d.fail[document::E_CHAR, c.pos];
        };
        expr k = char_at[d, src, c]?;
        set c.pos += k;
    };
    return Ok[0];
}

// <?target ...?> (cursor on '<')
private func pi[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n     = src.len as i64;
    expr start = c.pos;
    set c.pos += 2;
    expr ne = name_end[src, c.pos];
    if[ne == c.pos] {
        return d.fail[document::E_CHAR, c.pos];
    };
    expr target = src[c.pos until ne];
    if[strings::equal_fold[target, "xml"]] {
        return d.fail[document::E_TAG, start];
    };
    set c.pos = ne;
    if[at[src, c.pos, "?>"]] {
        set c.pos += 2;
        return Ok[0];
    };
    if[!skip_s[src, c]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    limit {
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, start];
        };
        if[at[src, c.pos, "?>"]] {
            set c.pos += 2;
            return Ok[0];
        };
        expr k = char_at[d, src, c]?;
        set c.pos += k;
    };
    return Ok[0];
}

// a quoted literal: the position after it (cursor moves there)
private func quoted[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.pos >= n || (src[c.pos] != 34 && src[c.pos] != 39)] {
        return d.fail[document::E_CHAR, c.pos];
    };
    expr q     = src[c.pos];
    expr start = c.pos;
    set c.pos += 1;
    limit[c.pos < n && src[c.pos] != q] {
        expr k = char_at[d, src, c]?;
        set c.pos += k;
    };
    if[c.pos >= n] {
        return d.fail[document::E_UNCLOSED, start];
    };
    set c.pos += 1;
    return Ok[c.pos];
}

private func pubid_ok[s: str] return[bool] {
    over[i = 0 until s.len] {
        expr ch = s[i];
        if[!(ch == 32 || ch == 13 || ch == 10 || (ch >= 97 && ch <= 122) || (ch >= 65 && ch <= 90) || (ch >= 48 && ch <= 57) || strings::find_byte["-'()+,./:=?;!*#@$_%", ch] >= 0)] {
            return false;
        };
    };
    return true;
}

// SYSTEM "x" | PUBLIC "p" "x"; true when one was present
private func external_id[
    d: document::document,
    src: str,
    c: document::cursor,
    system_optional: bool,
] return[bool!document::FormatError] {
    if[at[src, c.pos, "SYSTEM"]] {
        set c.pos += 6;
        if[!skip_s[src, c]] {
            d.fail[document::E_CHAR, c.pos]?;
        };
        quoted[d, src, c]?;
        return Ok[true];
    };
    if[at[src, c.pos, "PUBLIC"]] {
        set c.pos += 6;
        if[!skip_s[src, c]] {
            d.fail[document::E_CHAR, c.pos]?;
        };
        expr p0 = c.pos;
        quoted[d, src, c]?;
        if[!pubid_ok[src[p0 + 1 until c.pos - 1]]] {
            d.fail[document::E_CHAR, p0]?;
        };
        expr had_s = skip_s[src, c];
        if[c.pos < src.len as i64 && (src[c.pos] == 34 || src[c.pos] == 39)] {
            if[!had_s] {
                d.fail[document::E_CHAR, c.pos]?;
            };
            quoted[d, src, c]?;
        } else if[!system_optional] {
            d.fail[document::E_CHAR, c.pos]?;
        };
        return Ok[true];
    };
    return Ok[false];
}

// <!ENTITY ...> in the internal subset (cursor on '<')
private func entity_decl[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n     = src.len as i64;
    expr start = c.pos;
    set c.pos += 8;
    if[!skip_s[src, c]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    mut param = false;
    if[c.pos < n && src[c.pos] == 37] {
        set param = true;
        set c.pos += 1;
        if[!skip_s[src, c]] {
            return d.fail[document::E_CHAR, c.pos];
        };
    };
    expr ne = name_end[src, c.pos];
    if[ne == c.pos] {
        return d.fail[document::E_CHAR, c.pos];
    };
    expr name = src[c.pos until ne];
    set c.pos = ne;
    if[!skip_s[src, c]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    // the first declaration of a name wins
    expr known    = find_entity[st, name];
    expr name_off = st.text.count[];
    over[i = 0 until name.len] {
        match st.text.push[name[i]] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, c.pos]; }, };
    };
    expr val_off = st.text.count[];
    mut external = false;
    mut unparsed = false;
    if[c.pos < n && (src[c.pos] == 34 || src[c.pos] == 39)] {
        // EntityValue: char references expanded now, entity references kept;
        // parameter-entity references are not allowed in the internal subset
        expr q = src[c.pos];
        set c.pos += 1;
        limit[c.pos < n && src[c.pos] != q] {
            expr ch = src[c.pos];
            if[ch == 37] {
                return d.fail[document::E_CHAR, c.pos];
            };
            if[ch == 38 && c.pos + 1 < n && src[c.pos + 1] == 35] {
                expr cp = char_ref[d, src, c]?;
                // UTF-8 into st.text
                expr mark = d.mark[];
                d.push_utf8[cp]?;
                expr enc = d.pool_str[mark, d.mark[] - mark];
                over[i = 0 until enc.len] {
                    match st.text.push[enc[i]] { Ok[x] => {}, Err[e] => { return d.fail[
                        document::E_MEMORY,
                        c.pos,
                    ]; }, };
                };
                d.truncate[mark];
            } else if[ch == 38] {
                expr re = name_end[src, c.pos + 1];
                if[re == c.pos + 1 || re >= n || src[re] != 59] {
                    return d.fail[document::E_ESCAPE, c.pos];
                };
                over[i = c.pos until re + 1] {
                    match st.text.push[src[i]] { Ok[x] => {}, Err[e] => { return d.fail[
                        document::E_MEMORY,
                        c.pos,
                    ]; }, };
                };
                set c.pos = re + 1;
            } else {
                expr k = char_at[d, src, c]?;
                over[j = 0 until k] {
                    match st.text.push[src[c.pos + j]] { Ok[x] => {}, Err[e] => { return d.fail[
                        document::E_MEMORY,
                        c.pos,
                    ]; }, };
                };
                set c.pos += k;
            };
        };
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, start];
        };
        set c.pos += 1;
    } else {
        if[!(external_id[d, src, c, false]?)] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set external = true;
        expr had_s   = skip_s[src, c];
        if[at[src, c.pos, "NDATA"]] {
            set unparsed = true;
            if[param || !had_s] {
                return d.fail[document::E_CHAR, c.pos];
            };
            set c.pos += 5;
            if[!skip_s[src, c]] {
                return d.fail[document::E_CHAR, c.pos];
            };
            expr nn = name_end[src, c.pos];
            if[nn == c.pos] {
                return d.fail[document::E_CHAR, c.pos];
            };
            set c.pos = nn;
        };
    };
    skip_s[src, c];
    if[c.pos >= n || src[c.pos] != 62] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos += 1;
    if[!param && known == NONE] {
        mut ext_flag: i64 = 0;
        if[external] {
            set ext_flag = 1;
        };
        if[unparsed] {
            set ext_flag = 2;
        };
        expr rec: array[i64, 5] = [name_off, name.len as i64, val_off, st.text.count[] - val_off, ext_flag];
        over[i = 0 until 5] {
            match st.ents.push[rec[i]] { Ok[x] => {}, Err[e] => { return d.fail[document::E_MEMORY, c.pos]; }, };
        };
    };
    return Ok[0];
}

// a keyword at the cursor followed by a non-name character
private func keyword[src: str, c: document::cursor, kw: str] return[bool] {
    if[!at[src, c.pos, kw]] {
        return false;
    };
    expr e = c.pos + kw.len as i64;
    if[e < src.len as i64] {
        expr cp = document::utf8_decode[src, e];
        if[cp >= 0 && name_char[cp]] {
            return false;
        };
    };
    set c.pos = e;
    return true;
}

private func need_name[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    expr ne = name_end[src, c.pos];
    if[ne == c.pos] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos = ne;
    return Ok[ne];
}

private func need_s[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    if[!skip_s[src, c]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    return Ok[0];
}

private func need_byte[d: document::document, src: str, c: document::cursor, ch: u8] return[i64!document::FormatError] {
    if[c.pos >= src.len as i64 || src[c.pos] != ch] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos += 1;
    return Ok[0];
}

private func modifier[src: str, c: document::cursor] {
    if[c.pos < src.len as i64 && (src[c.pos] == 63 || src[c.pos] == 42 || src[c.pos] == 43)] {
        set c.pos += 1;
    };
}

// a content particle: Name | choice | seq, then ? * +
private func cp[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    if[c.pos < src.len as i64 && src[c.pos] == 40] {
        group[d, src, c]?;
    } else {
        need_name[d, src, c]?;
    };
    modifier[src, c];
    return Ok[0];
}

// ( cp (| cp)+ ) or ( cp (, cp)* ), cursor on '('
private func group[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    set c.pos += 1;
    skip_s[src, c];
    cp[d, src, c]?;
    mut sep: u8 = 0;
    limit {
        skip_s[src, c];
        if[c.pos >= src.len as i64] {
            return d.fail[document::E_UNCLOSED, c.pos];
        };
        expr ch = src[c.pos];
        if[ch == 41] {
            set c.pos += 1;
            set c.depth -= 1;
            return Ok[0];
        };
        if[(ch != 124 && ch != 44) || (sep != 0 && ch != sep)] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set sep = ch;
        set c.pos += 1;
        skip_s[src, c];
        cp[d, src, c]?;
    };
    return Ok[0];
}

// <!ELEMENT Name contentspec> (cursor on '<')
private func element_decl[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    set c.pos += 9;
    need_s[d, src, c]?;
    need_name[d, src, c]?;
    need_s[d, src, c]?;
    if[keyword[src, c, "EMPTY"] || keyword[src, c, "ANY"]] {
    } else {
        need_byte[d, src, c, 40]?;
        skip_s[src, c];
        if[at[src, c.pos, "#PCDATA"]] {
            // Mixed: (#PCDATA) or (#PCDATA | a | b)*
            set c.pos += 7;
            mut names = false;
            limit {
                skip_s[src, c];
                if[c.pos >= src.len as i64 || src[c.pos] != 124] {
                    break;
                };
                set c.pos += 1;
                skip_s[src, c];
                need_name[d, src, c]?;
                set names = true;
            };
            need_byte[d, src, c, 41]?;
            if[names] {
                need_byte[d, src, c, 42]?;
            } else if[c.pos < src.len as i64 && src[c.pos] == 42] {
                set c.pos += 1;
            };
        } else {
            set c.pos -= 1;
            limit[src[c.pos] != 40][c.pos -= 1] {};
            group[d, src, c]?;
            modifier[src, c];
        };
    };
    skip_s[src, c];
    return need_byte[d, src, c, 62];
}

// <!ATTLIST Name AttDef*> (cursor on '<')
private func attlist_decl[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    set c.pos += 9;
    need_s[d, src, c]?;
    need_name[d, src, c]?;
    limit {
        expr had_s = skip_s[src, c];
        if[c.pos < n && src[c.pos] == 62] {
            set c.pos += 1;
            return Ok[0];
        };
        if[!had_s] {
            return d.fail[document::E_CHAR, c.pos];
        };
        need_name[d, src, c]?;
        need_s[d, src, c]?;
        // AttType
        if[keyword[src, c, "CDATA"] || keyword[src, c, "IDREFS"] || keyword[src, c, "IDREF"] || keyword[src, c, "ID"] ||
            keyword[src, c, "ENTITIES"] || keyword[src, c, "ENTITY"] || keyword[src, c, "NMTOKENS"] || keyword[src, c, "NMTOKEN"]] {
        } else {
            expr notation = keyword[src, c, "NOTATION"];
            if[notation] {
                need_s[d, src, c]?;
            };
            need_byte[d, src, c, 40]?;
            limit {
                skip_s[src, c];
                // Nmtoken (or a Name for NOTATION)
                expr p0 = c.pos;
                limit[c.pos < n] {
                    expr ch = document::utf8_decode[src, c.pos];
                    if[ch < 0 || !name_char[ch]] {
                        break;
                    };
                    set c.pos += document::utf8_len_at[src, c.pos];
                };
                if[c.pos == p0 || (notation && name_end[src, p0] != c.pos)] {
                    return d.fail[document::E_CHAR, c.pos];
                };
                skip_s[src, c];
                if[c.pos >= n || src[c.pos] != 124] {
                    break;
                };
                set c.pos += 1;
            };
            need_byte[d, src, c, 41]?;
        };
        need_s[d, src, c]?;
        // DefaultDecl
        if[keyword[src, c, "#REQUIRED"] || keyword[src, c, "#IMPLIED"]] {
        } else {
            if[keyword[src, c, "#FIXED"]] {
                need_s[d, src, c]?;
            };
            if[c.pos >= n || (src[c.pos] != 34 && src[c.pos] != 39)] {
                return d.fail[document::E_CHAR, c.pos];
            };
            expr q = src[c.pos];
            set c.pos += 1;
            expr mark = d.mark[];
            att_text[d, src, c, st, q, false]?;
            d.truncate[mark];
        };
    };
    return Ok[0];
}

// <!NOTATION Name (ExternalID | PublicID)> (cursor on '<')
private func notation_decl[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    set c.pos += 10;
    need_s[d, src, c]?;
    need_name[d, src, c]?;
    need_s[d, src, c]?;
    if[!(external_id[d, src, c, true]?)] {
        return d.fail[document::E_CHAR, c.pos];
    };
    skip_s[src, c];
    return need_byte[d, src, c, 62];
}

// <!DOCTYPE name ExternalID? [ internal subset ]? > (cursor on '<')
private func doctype[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n     = src.len as i64;
    expr start = c.pos;
    set c.pos += 9;
    if[!skip_s[src, c]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    expr ne = name_end[src, c.pos];
    if[ne == c.pos] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos  = ne;
    expr had_s = skip_s[src, c];
    if[at[src, c.pos, "SYSTEM"] || at[src, c.pos, "PUBLIC"]] {
        if[!had_s] {
            return d.fail[document::E_CHAR, c.pos];
        };
        external_id[d, src, c, false]?;
        set st.unknowable = true;
        skip_s[src, c];
    };
    if[c.pos < n && src[c.pos] == 91] {
        set c.pos += 1;
        limit {
            skip_s[src, c];
            if[c.pos >= n] {
                return d.fail[document::E_UNCLOSED, start];
            };
            if[src[c.pos] == 93] {
                set c.pos += 1;
                break;
            };
            if[at[src, c.pos, "<!--"]] {
                comment[d, src, c]?;
            } else if[at[src, c.pos, "<?"]] {
                pi[d, src, c]?;
            } else if[at[src, c.pos, "<!ENTITY"]] {
                entity_decl[d, src, c, st]?;
            } else if[at[src, c.pos, "<!ELEMENT"]] {
                element_decl[d, src, c]?;
            } else if[at[src, c.pos, "<!ATTLIST"]] {
                attlist_decl[d, src, c, st]?;
            } else if[at[src, c.pos, "<!NOTATION"]] {
                notation_decl[d, src, c]?;
            } else if[src[c.pos] == 37] {
                // a parameter-entity reference: later declarations may depend on it
                expr re = name_end[src, c.pos + 1];
                if[re == c.pos + 1 || re >= n || src[re] != 59] {
                    return d.fail[document::E_CHAR, c.pos];
                };
                set c.pos         = re + 1;
                set st.unknowable = true;
            } else {
                return d.fail[document::E_CHAR, c.pos];
            };
        };
        skip_s[src, c];
    };
    if[c.pos >= n || src[c.pos] != 62] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos += 1;
    return Ok[0];
}

// ---- elements --------------------------------------------------------------------------------

// an element (cursor on '<'), added under parent (the document node for the root)
private func element[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    parent: i64,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[c.depth >= document::MAX_DEPTH] {
        return d.fail[document::E_DEPTH, c.pos];
    };
    set c.depth += 1;
    expr start = c.pos;
    set c.pos += 1;
    expr ne = name_end[src, c.pos];
    if[ne == c.pos] {
        return d.fail[document::E_CHAR, c.pos];
    };
    expr name = src[c.pos until ne];
    set c.pos = ne;
    expr el   = d.add_table[]?;
    d.put_key[parent, name, el]?;
    // attributes
    limit {
        expr had_s = skip_s[src, c];
        if[c.pos >= n] {
            return d.fail[document::E_UNCLOSED, start];
        };
        if[at[src, c.pos, "/>"]] {
            set c.pos += 2;
            set c.depth -= 1;
            return Ok[el];
        };
        if[src[c.pos] == 62] {
            set c.pos += 1;
            break;
        };
        if[!had_s] {
            return d.fail[document::E_CHAR, c.pos];
        };
        expr an = name_end[src, c.pos];
        if[an == c.pos] {
            return d.fail[document::E_CHAR, c.pos];
        };
        expr aname_at = c.pos;
        expr koff     = d.mark[];
        d.push_byte[64]?;
        d.push_str[src[c.pos until an]]?;
        expr klen = d.mark[] - koff;
        if[d.get[el, d.pool_str[koff, klen]] != NONE] {
            return d.fail[document::E_DUPLICATE, aname_at];
        };
        set c.pos = an;
        skip_s[src, c];
        if[c.pos >= n || src[c.pos] != 61] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 1;
        skip_s[src, c];
        if[c.pos >= n || (src[c.pos] != 34 && src[c.pos] != 39)] {
            return d.fail[document::E_CHAR, c.pos];
        };
        expr q = src[c.pos];
        set c.pos += 1;
        expr voff = d.mark[];
        att_text[d, src, c, st, q, false]?;
        expr v = d.add[document::STRING, voff, d.mark[] - voff]?;
        d.append_keyed[el, koff, klen, v];
    };
    content[d, src, c, st, el]?;
    // the end tag
    if[!at[src, c.pos, "</"]] {
        return d.fail[document::E_UNCLOSED, start];
    };
    set c.pos += 2;
    expr ee = name_end[src, c.pos];
    if[!strings::equal[src[c.pos until ee], name]] {
        return d.fail[document::E_TAG, c.pos];
    };
    set c.pos = ee;
    skip_s[src, c];
    if[c.pos >= n || src[c.pos] != 62] {
        return d.fail[document::E_CHAR, c.pos];
    };
    set c.pos += 1;
    set c.depth -= 1;
    return Ok[el];
}

// content up to (not including) "</" or the end of src; text into #text
// runs under el. In an entity's replacement text, `in_entity` is set and
// the whole text must be consumed.
private func content[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
    el: i64,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    limit {
        if[c.pos >= n] {
            return Ok[0];
        };
        expr ch = src[c.pos];
        if[ch == 60] {
            if[at[src, c.pos, "</"]] {
                run_close[d, st, el]?;
                return Ok[0];
            };
            if[at[src, c.pos, "<!--"]] {
                comment[d, src, c]?;
            } else if[at[src, c.pos, "<![CDATA["]] {
                expr start = c.pos;
                set c.pos += 9;
                run_open[d, st];
                limit[!at[src, c.pos, "]]>"]] {
                    if[c.pos >= n] {
                        return d.fail[document::E_UNCLOSED, start];
                    };
                    copy_char[d, src, c]?;
                };
                set c.pos += 3;
            } else if[at[src, c.pos, "<?"]] {
                pi[d, src, c]?;
            } else if[at[src, c.pos, "<!"]] {
                return d.fail[document::E_CHAR, c.pos];
            } else {
                run_close[d, st, el]?;
                element[d, src, c, st, el]?;
            };
        } else if[ch == 38] {
            if[c.pos + 1 < n && src[c.pos + 1] == 35] {
                expr cp = char_ref[d, src, c]?;
                run_open[d, st];
                d.push_utf8[cp]?;
            } else {
                expr start = c.pos;
                expr ne    = name_end[src, c.pos + 1];
                if[ne == c.pos + 1 || ne >= n || src[ne] != 59] {
                    return d.fail[document::E_ESCAPE, start];
                };
                expr name = src[c.pos + 1 until ne];
                set c.pos = ne + 1;
                expr pre  = predefined[name];
                if[pre >= 0] {
                    run_open[d, st];
                    d.push_byte[pre as u8]?;
                } else {
                    expr e = find_entity[st, name];
                    if[e == NONE] {
                        if[!st.unknowable || st.standalone] {
                            return d.fail[document::E_ALIAS, start];
                        };
                    } else if[st.ents.get[e + 4] == 2] {
                        // an unparsed (NDATA) entity cannot be referenced
                        return d.fail[document::E_ALIAS, start];
                    } else if[st.ents.get[e + 4] == 0] {
                        expand_guard[d, st, e, start]?;
                        set st.edepth += 1;
                        mut ec       = document::cursor_new[];
                        set ec.depth = c.depth;
                        expr ev      = entity_value[st, e];
                        expr r       = content[d, ev, ec, st, el];
                        set st.edepth -= 1;
                        r?;
                        if[ec.pos < ev.len as i64] {
                            // an end tag inside replacement text
                            return d.fail[document::E_TAG, start];
                        };
                    };
                };
            };
        } else {
            if[ch == 93 && at[src, c.pos, "]]>"]] {
                return d.fail[document::E_CHAR, c.pos];
            };
            run_open[d, st];
            copy_char[d, src, c]?;
        };
    };
    return Ok[0];
}

// ---- the document ----------------------------------------------------------------------------

// <?xml version="1.x" encoding="..." standalone="yes|no"?>
private func xml_decl[
    d: document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    set c.pos += 5;
    mut seen: i64 = 0;
    limit {
        expr had_s = skip_s[src, c];
        if[at[src, c.pos, "?>"]] {
            set c.pos += 2;
            break;
        };
        if[!had_s] {
            return d.fail[document::E_CHAR, c.pos];
        };
        expr ne        = name_end[src, c.pos];
        expr name      = src[c.pos until ne];
        mut which: i64 = 0;
        if[strings::equal[name, "version"]] {
            set which = 1;
        } else if[strings::equal[name, "encoding"]] {
            set which = 2;
        } else if[strings::equal[name, "standalone"]] {
            set which = 3;
        };
        if[which <= seen || (seen == 0 && which != 1)] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set seen  = which;
        set c.pos = ne;
        skip_s[src, c];
        if[c.pos >= n || src[c.pos] != 61] {
            return d.fail[document::E_CHAR, c.pos];
        };
        set c.pos += 1;
        skip_s[src, c];
        expr v0 = c.pos;
        quoted[d, src, c]?;
        expr v = src[v0 + 1 until c.pos - 1];
        if[which == 1] {
            if[v.len < 3 || !strings::starts_with[v, "1."]] {
                return d.fail[document::E_CHAR, v0];
            };
            over[i = 2 until v.len] {
                if[v[i] < 48 || v[i] > 57] {
                    return d.fail[document::E_CHAR, v0];
                };
            };
        } else if[which == 2] {
            if[v.len == 0 || !((v[0] >= 65 && v[0] <= 90) || (v[0] >= 97 && v[0] <= 122))] {
                return d.fail[document::E_CHAR, v0];
            };
            over[i = 1 until v.len] {
                expr ch = v[i];
                if[!((ch >= 65 && ch <= 90) || (ch >= 97 && ch <= 122) || (ch >= 48 && ch <= 57) || ch == 46 || ch == 95 || ch == 45)] {
                    return d.fail[document::E_CHAR, v0];
                };
            };
        } else {
            if[strings::equal[v, "yes"]] {
                set st.standalone = true;
            } else if[!strings::equal[v, "no"]] {
                return d.fail[document::E_CHAR, v0];
            };
        };
    };
    if[seen == 0] {
        return d.fail[document::E_CHAR, c.pos];
    };
    return Ok[0];
}

// comments, PIs and whitespace (the prolog and after the root)
private func misc[d: document::document, src: str, c: document::cursor] return[i64!document::FormatError] {
    limit {
        skip_s[src, c];
        if[at[src, c.pos, "<!--"]] {
            comment[d, src, c]?;
        } else if[at[src, c.pos, "<?"]] {
            pi[d, src, c]?;
        } else {
            return Ok[0];
        };
    };
    return Ok[0];
}

private func parse_into[
    d: inout document::document,
    src: str,
    c: document::cursor,
    st: state,
] return[i64!document::FormatError] {
    expr n = src.len as i64;
    if[n >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF] {
        set c.pos = 3;
    };
    if[at[src, c.pos, "<?xml"] && blank_after[src, c.pos + 5]] {
        xml_decl[d, src, c, st]?;
    };
    misc[d, src, c]?;
    if[at[src, c.pos, "<!DOCTYPE"]] {
        doctype[d, src, c, st]?;
        misc[d, src, c]?;
    };
    if[c.pos >= n || src[c.pos] != 60 || at[src, c.pos, "<!"] || at[src, c.pos, "</"]] {
        return d.fail[document::E_CHAR, c.pos];
    };
    expr root = d.add_table[]?;
    element[d, src, c, st, root]?;
    misc[d, src, c]?;
    if[c.pos < n] {
        return d.fail[document::E_TRAILING, c.pos];
    };
    return Ok[root];
}

private func blank_after[src: str, i: i64] return[bool] {
    return i < src.len as i64 && (is_s[src[i]] || src[i] == 63);
}

// Parse an XML document (UTF-8) into d; a TABLE holding the root element.
func parse[d: inout document::document, src: str, a: allocator::allocator] return[i64!document::FormatError] {
    mut c = document::cursor_new[];
    mut st = state[
        ents = vector_new[i64][a],
        text = vector_new[u8][a],
        unknowable = false,
        standalone = false,
        expanded = 0,
        edepth = 0,
        run = NONE,
    ];
    expr r = parse_into[d, src, c, st];
    st.ents.deinit[];
    st.text.deinit[];
    return r;
}

/*
 * ---- writing ---------------------------------------------------------------------------------
 *
 * xml::write[d, root, w] writes the tree parse builds back as XML: root is
 * a TABLE with exactly one entry, the root element. In an element TABLE,
 * "@name" entries become attributes, "#text" entries escaped character
 * data, TABLE entries child elements; a scalar entry k becomes <k>text</k>
 * (NULL: <k/>) and an ARRAY entry k repeats element k once per item, so
 * JSON-shaped trees can be written too. Names that are not XML Names give
 * Err[InvalidArgument]. write_pretty indents elements that hold no text
 * (so whitespace in mixed content is never invented). Parsing the output
 * gives back the same tree (checked over the W3C suite's accepted cases).
 */

private func name_ok[s: str] return[bool] {
    return s.len > 0 && name_end[s, 0] == s.len as i64;
}

// text with &, <, > escaped (and CR as &#13;); in_attr adds " and tab/LF/CR
private func write_escaped[w: writer::writer, s: str, in_attr: bool] return[i64!errors::CoreError] {
    mut run: i64 = 0;
    over[i = 0 until s.len] {
        expr ch = s[i];
        mut rep = "";
        if[ch == 38] { set rep = "&amp;"; }
        else if[ch == 60] { set rep = "&lt;"; }
        else if[ch == 62] { set rep = "&gt;"; }
        else if[ch == 13] { set rep = "&#13;"; }
        else if[in_attr && ch == 34] { set rep = "&quot;"; }
        else if[in_attr && ch == 9] { set rep = "&#9;"; }
        else if[in_attr && ch == 10] { set rep = "&#10;"; };
        if[rep.len > 0] {
            if[i as i64 > run] {
                w.write_str[s[run until i]]?;
            };
            w.write_str[rep]?;
            set run = i as i64 + 1;
        };
    };
    if[s.len as i64 > run] {
        w.write_str[s[run until s.len]]?;
    };
    return Ok[0];
}

// a scalar node's text, escaped
private func write_scalar_text[
    d: document::document,
    n: i64,
    w: writer::writer,
    in_attr: bool,
] return[i64!errors::CoreError] {
    expr k = d.kind[n];
    if[k == document::STRING || k == document::DATETIME] {
        return write_escaped[w, d.text_of[n], in_attr];
    };
    if[k == document::INT] {
        return json::write_int[w, d.as_int[n]];
    };
    if[k == document::FLOAT] {
        return json::write_float[w, d.as_float[n]];
    };
    if[k == document::BOOL] {
        if[d.as_bool[n]] {
            return w.write_str["true"];
        };
        return w.write_str["false"];
    };
    if[k == document::NULL] {
        return Ok[0];
    };
    return Err[errors::CoreError.InvalidArgument];
}

private func is_attr[d: document::document, n: i64] return[bool] {
    expr key = d.key_of[n];
    return key.len > 0 && key[0] == 64;
}

private func is_text[d: document::document, n: i64] return[bool] {
    return strings::equal[d.key_of[n], "#text"];
}

private func newline_indent[w: writer::writer, depth: i64, pretty: i64] return[i64!errors::CoreError] {
    w.write_byte[10]?;
    return w.repeat[32, depth * pretty];
}

// element `name` for node n (TABLE, ARRAY of them, or a scalar)
private func write_element[
    d: document::document,
    name: str,
    n: i64,
    w: writer::writer,
    pretty: i64,
    depth: i64,
] return[i64!errors::CoreError] {
    if[!name_ok[name]] {
        return Err[errors::CoreError.InvalidArgument];
    };
    expr k = d.kind[n];
    if[k == document::ARRAY] {
        mut it   = d.first[n];
        mut more = false;
        limit[it != NONE] {
            if[more && pretty > 0] {
                newline_indent[w, depth, pretty]?;
            };
            write_element[d, name, it, w, pretty, depth]?;
            set more = true;
            set it   = d.next[it];
        };
        return Ok[0];
    };
    w.write_byte[60]?;
    w.write_str[name]?;
    if[k != document::TABLE] {
        if[k == document::NULL] {
            return w.write_str["/>"];
        };
        w.write_byte[62]?;
        write_scalar_text[d, n, w, false]?;
    } else {
        // attributes
        mut content  = 0;
        mut has_text = false;
        mut ch       = d.first[n];
        limit[ch != NONE] {
            if[is_attr[d, ch]] {
                expr an = d.key_of[ch];
                if[!name_ok[an[1 until an.len]]] {
                    return Err[errors::CoreError.InvalidArgument];
                };
                w.write_byte[32]?;
                w.write_str[an[1 until an.len]]?;
                w.write_str["=\""]?;
                write_scalar_text[d, ch, w, true]?;
                w.write_byte[34]?;
            } else {
                set content += 1;
                if[is_text[d, ch]] {
                    set has_text = true;
                };
            };
            set ch = d.next[ch];
        };
        if[content == 0] {
            return w.write_str["/>"];
        };
        w.write_byte[62]?;
        expr indent_here = pretty > 0 && !has_text;
        set ch           = d.first[n];
        limit[ch != NONE] {
            if[is_text[d, ch]] {
                write_scalar_text[d, ch, w, false]?;
            } else if[!is_attr[d, ch]] {
                if[indent_here] {
                    newline_indent[w, depth + 1, pretty]?;
                };
                write_element[d, d.key_of[ch], ch, w, pretty, depth + 1]?;
            };
            set ch = d.next[ch];
        };
        if[indent_here] {
            newline_indent[w, depth, pretty]?;
        };
    };
    w.write_str["</"]?;
    w.write_str[name]?;
    return w.write_byte[62];
}

private func write_doc[d: document::document, root: i64, w: writer::writer, pretty: i64] return[i64!errors::CoreError] {
    if[d.kind[root] != document::TABLE || d.len[root] != 1] {
        return Err[errors::CoreError.InvalidArgument];
    };
    expr el = d.first[root];
    if[d.kind[el] == document::ARRAY] {
        return Err[errors::CoreError.InvalidArgument];
    };
    write_element[d, d.key_of[el], el, w, pretty, 0]?;
    return w.write_byte[10];
}

// the tree parse gives (a TABLE holding the root element) as compact XML
func write[d: document::document, root: i64, w: writer::writer] return[i64!errors::CoreError] {
    return write_doc[d, root, w, 0];
}

// the same, indenting elements that contain no text by `spaces` per level
func write_pretty[d: document::document, root: i64, w: writer::writer, spaces: i64] return[i64!errors::CoreError] {
    return write_doc[d, root, w, spaces];
}
