/*
 * std/encoding/document — the tree every structured-text parser builds
 * (JSON, TOML, YAML; XML has its own element tree in encoding/xml).
 *
 * A document is two flat buffers over one allocator: a node table and a
 * byte pool. Nodes are addressed by index (i64, 0 is the root, -1 is
 * "none"), so a document is cheap to build, has no per-node allocations,
 * and is freed in one call:
 *
 *   mut d = document::document_new[a];
 *   match json::parse[d, text] { Ok[root] => ..., Err[e] => ... };
 *   d.kind[root]  d.get[root, "name"]  d.at[root, 3]  d.text_of[n]
 *   d.deinit[];
 *
 * Strings are copied into the pool with escapes already resolved, so the
 * source text may be released once parsing returns. Children of arrays and
 * tables are a singly linked list in insertion order (first / next), with
 * the last child cached so appends are O(1).
 */

mode[functional];

use[std::core::strings];
use[std::core::math];
use[std::core::floatconv];
use[std::alloc::allocator];
use[vector_new from std::collections::vector];
use[std::collections::vector];

// node kinds
const NULL: i64   = 0;
const BOOL: i64   = 1;
const INT: i64    = 2;
const FLOAT: i64  = 3;
const STRING: i64 = 4;
const ARRAY: i64  = 5;
const TABLE: i64  = 6;
// a date, time or date-time kept as its source text (TOML, YAML timestamps)
const DATETIME: i64 = 7;

const NONE: i64 = 0 - 1;

func kind_name[k: i64] return[str] {
    if[k == NULL] { return "null"; };
    if[k == BOOL] { return "bool"; };
    if[k == INT] { return "integer"; };
    if[k == FLOAT] { return "float"; };
    if[k == STRING] { return "string"; };
    if[k == ARRAY] { return "array"; };
    if[k == TABLE] { return "table"; };
    if[k == DATETIME] { return "datetime"; };
    return "?";
}

// One node. `a`/`b` by kind: BOOL/INT a = value; FLOAT a = f64 bits;
// STRING/DATETIME a = pool offset, b = length; ARRAY/TABLE a = first child,
// b = child count. Every child of a TABLE has a key (koff/klen into the pool).
store node {
    mut kind: i64;
    mut a:    i64;
    mut b:    i64;
    mut koff: i64;
    mut klen: i64;
    mut next: i64;
    mut last: i64;
    // free for the parser that built the node (TOML uses it to mark tables
    // that were defined explicitly, YAML for anchors)
    mut flags: i64;
}

store document {
    mut nodes: vector::vector[node];
    mut pool:  vector::vector[u8];
    // the last parse failure (E_* code) and its byte offset in the source
    mut err_code:   i64;
    mut err_offset: i64;

    // record a failure; always Err[Syntax] (Err[OutOfMemory] for E_MEMORY)
    op fail[self: document, code: i64, off: i64] return[i64!FormatError] {
        set self.err_code   = code;
        set self.err_offset = off;
        if[code == E_MEMORY] {
            return Err[FormatError.OutOfMemory];
        };
        return Err[FormatError.Syntax];
    }

    // discard every node and string (keeps the memory)
    op clear[self: inout document] {
        self.nodes.clear[];
        self.pool.clear[];
        set self.err_code   = E_NONE;
        set self.err_offset = 0;
    }

    // ---- building --------------------------------------------------------------------------

    // a new unattached node; its index
    op add[self: document, kind: i64, a: i64, b: i64] return[i64!FormatError] {
        mut n = node[kind = kind, a = a, b = b, koff = 0, klen = 0, next = NONE, last = NONE, flags = 0];
        if[kind == ARRAY || kind == TABLE] {
            set n.a = NONE;
            set n.b = 0;
        };
        match self.nodes.push[n] {
            Ok[i] => { return Ok[i]; },
            Err[e] => { return self.fail[E_MEMORY, self.err_offset]; },
        };
    }

    op add_null[self: document] return[i64!FormatError] {
        return self.add[NULL, 0, 0];
    }

    op add_bool[self: document, v: bool] return[i64!FormatError] {
        if[v] {
            return self.add[BOOL, 1, 0];
        };
        return self.add[BOOL, 0, 0];
    }

    op add_int[self: document, v: i64] return[i64!FormatError] {
        return self.add[INT, v, 0];
    }

    op add_float[self: document, v: f64] return[i64!FormatError] {
        return self.add[FLOAT, math::to_bits[v], 0];
    }

    op add_array[self: document] return[i64!FormatError] {
        return self.add[ARRAY, 0, 0];
    }

    op add_table[self: document] return[i64!FormatError] {
        return self.add[TABLE, 0, 0];
    }

    // the pool offset where the next pushed byte will land
    op mark[self: document] return[i64] {
        return self.pool.count[];
    }

    // drop pool bytes from mark on (scratch encoding)
    op truncate[self: inout document, mark: i64] {
        if[mark >= 0 && mark <= self.pool.count[]] {
            set self.pool.len = mark;
        };
    }

    op push_byte[self: inout document, c: u8] return[i64!FormatError] {
        match self.pool.push[c] {
            Ok[i] => { return Ok[i]; },
            Err[e] => { return self.fail[E_MEMORY, self.err_offset]; },
        };
    }

    op push_str[self: inout document, s: str] return[i64!FormatError] {
        expr at = self.pool.count[];
        over[i = 0 until s.len] {
            self.push_byte[s[i]]?;
        };
        return Ok[at];
    }

    // the pool's own bytes [off, off+len) once more, where the next byte lands;
    // as a str they could move while they are read
    op push_again[self: inout document, off: i64, len: i64] return[i64!FormatError] {
        expr at = self.pool.count[];
        over[i = 0 until len] {
            self.push_byte[self.pool.get[off + i]]?;
        };
        return Ok[at];
    }

    // a code point as UTF-8; false for a surrogate or a value past U+10FFFF
    op push_utf8[self: inout document, cp: i64] return[bool!FormatError] {
        if[cp < 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)] {
            return Ok[false];
        };
        if[cp < 0x80] {
            self.push_byte[cp as u8]?;
        } else if[cp < 0x800] {
            self.push_byte[(0xC0 | (cp >> 6)) as u8]?;
            self.push_byte[(0x80 | (cp & 0x3F)) as u8]?;
        } else if[cp < 0x10000] {
            self.push_byte[(0xE0 | (cp >> 12)) as u8]?;
            self.push_byte[(0x80 | ((cp >> 6) & 0x3F)) as u8]?;
            self.push_byte[(0x80 | (cp & 0x3F)) as u8]?;
        } else {
            self.push_byte[(0xF0 | (cp >> 18)) as u8]?;
            self.push_byte[(0x80 | ((cp >> 12) & 0x3F)) as u8]?;
            self.push_byte[(0x80 | ((cp >> 6) & 0x3F)) as u8]?;
            self.push_byte[(0x80 | (cp & 0x3F)) as u8]?;
        };
        return Ok[true];
    }

    // a STRING (or DATETIME) node over pool bytes [start, mark)
    op add_text[self: document, kind: i64, start: i64] return[i64!FormatError] {
        return self.add[kind, start, self.pool.count[] - start];
    }

    op add_string[self: inout document, s: str] return[i64!FormatError] {
        expr at = self.push_str[s]?;
        return self.add[STRING, at, s.len as i64];
    }

    // append child to an ARRAY
    op append[self: document, parent: i64, child: i64] {
        mut p = self.nodes.get[parent];
        if[p.last == NONE] {
            set p.a = child;
        } else {
            mut l      = self.nodes.get[p.last];
            set l.next = child;
            self.nodes.put[p.last, l];
        };
        set p.last = child;
        set p.b += 1;
        self.nodes.put[parent, p];
    }

    // append child to a TABLE under the key at pool bytes [koff, koff+klen)
    op append_keyed[self: document, parent: i64, koff: i64, klen: i64, child: i64] {
        mut c      = self.nodes.get[child];
        set c.koff = koff;
        set c.klen = klen;
        self.nodes.put[child, c];
        self.append[parent, child];
    }

    op put_key[self: inout document, parent: i64, key: str, child: i64] return[i64!FormatError] {
        expr at = self.push_str[key]?;
        self.append_keyed[parent, at, key.len as i64, child];
        return Ok[child];
    }

    op set_flags[self: document, n: i64, f: i64] {
        mut x       = self.nodes.get[n];
        set x.flags = f;
        self.nodes.put[n, x];
    }

    // replace node n's value with node m's (keeps n's key, links and flags)
    op assign[self: document, n: i64, m: i64] {
        mut x      = self.nodes.get[n];
        expr y     = self.nodes.get[m];
        set x.kind = y.kind;
        set x.a    = y.a;
        set x.b    = y.b;
        set x.last = y.last;
        self.nodes.put[n, x];
    }

    // ---- reading ---------------------------------------------------------------------------

    op count_nodes[self: document] return[i64] {
        return self.nodes.count[];
    }

    op kind[self: document, n: i64] return[i64] {
        if[n < 0 || n >= self.nodes.count[]] {
            return NONE;
        };
        return self.nodes.get[n].kind;
    }

    op flags[self: document, n: i64] return[i64] {
        return self.nodes.get[n].flags;
    }

    op is_null[self: document, n: i64] return[bool] {
        return self.kind[n] == NULL;
    }

    op as_bool[self: document, n: i64] return[bool] {
        return self.kind[n] == BOOL && self.nodes.get[n].a != 0;
    }

    // an INT's value (a FLOAT is truncated; anything else is 0)
    op as_int[self: document, n: i64] return[i64] {
        expr k = self.kind[n];
        if[k == INT || k == BOOL] {
            return self.nodes.get[n].a;
        };
        if[k == FLOAT] {
            return math::from_bits[self.nodes.get[n].a] as i64;
        };
        return 0;
    }

    op as_float[self: document, n: i64] return[f64] {
        expr k = self.kind[n];
        if[k == FLOAT] {
            return math::from_bits[self.nodes.get[n].a];
        };
        if[k == INT] {
            return self.nodes.get[n].a as f64;
        };
        return 0.0;
    }

    // pool bytes as a str view (valid until the document changes or is freed)
    op pool_str[self: document, off: i64, len: i64] return[str from self] {
        @unsafe {
            if[len <= 0] {
                return "";
            };
            return view[bitcast[self.pool.data + off, ptr[u8]], len] as str;
        };
    }

    // a STRING's or DATETIME's text; "" for other kinds
    op text_of[self: document, n: i64] return[str from self] {
        expr k = self.kind[n];
        if[k != STRING && k != DATETIME] {
            return "";
        };
        expr x = self.nodes.get[n];
        return self.pool_str[x.a, x.b];
    }

    // the key a TABLE child was stored under
    op key_of[self: document, n: i64] return[str from self] {
        expr x = self.nodes.get[n];
        return self.pool_str[x.koff, x.klen];
    }

    // number of children of an ARRAY or TABLE (0 otherwise)
    op len[self: document, n: i64] return[i64] {
        expr k = self.kind[n];
        if[k != ARRAY && k != TABLE] {
            return 0;
        };
        return self.nodes.get[n].b;
    }

    op first[self: document, n: i64] return[i64] {
        expr k = self.kind[n];
        if[(k != ARRAY && k != TABLE) || self.nodes.get[n].b == 0] {
            return NONE;
        };
        return self.nodes.get[n].a;
    }

    op next[self: document, n: i64] return[i64] {
        if[n < 0] {
            return NONE;
        };
        return self.nodes.get[n].next;
    }

    // child i of an ARRAY or TABLE, or NONE
    op at[self: document, n: i64, i: i64] return[i64] {
        mut c      = self.first[n];
        mut j: i64 = 0;
        limit[c != NONE && j < i][j += 1] {
            set c = self.nodes.get[c].next;
        };
        return c;
    }

    // the child of TABLE n with this key (the last one, if repeated), or NONE
    op get[self: document, n: i64, key: str] return[i64] {
        if[self.kind[n] != TABLE] {
            return NONE;
        };
        mut found = NONE;
        mut c     = self.first[n];
        limit[c != NONE] {
            if[strings::equal[self.key_of[c], key]] {
                set found = c;
            };
            set c = self.nodes.get[c].next;
        };
        return found;
    }

    // follow a dotted path of table keys ("server.http.port"); NONE if absent
    op path[self: document, n: i64, dotted: str] return[i64] {
        mut cur        = n;
        mut start: i64 = 0;
        expr total     = dotted.len as i64;
        over[i = 0 until total + 1] {
            if[i == total || dotted[i] == 46] {
                set cur = self.get[cur, dotted[start until i]];
                if[cur == NONE] {
                    return NONE;
                };
                set start = i + 1;
            };
        };
        return cur;
    }

    op deinit[self: inout document] {
        self.nodes.deinit[];
        self.pool.deinit[];
    }
}

func document_new[a: allocator::allocator] return[document] {
    return document[nodes = vector_new[node][a], pool = vector_new[u8][a], err_code = 0, err_offset = 0];
}

// ---- shared scanning helpers --------------------------------------------------------------

// ---- errors ----------------------------------------------------------------------------------

// Every parser fails with FormatError and records the reason and the byte
// offset on the document (err_code / err_offset); describe[] names the
// reason and line_of / column_of locate it in the source text.
errset FormatError {
    Syntax;
    OutOfMemory;
}

const E_NONE: i64        = 0;
const E_END: i64         = 1;
const E_CHAR: i64        = 2;
const E_ESCAPE: i64      = 3;
const E_NUMBER: i64      = 4;
const E_UTF8: i64        = 5;
const E_TRAILING: i64    = 6;
const E_DUPLICATE: i64   = 7;
const E_DEPTH: i64       = 8;
const E_CONTROL: i64     = 9;
const E_KEY: i64         = 10;
const E_REDEFINED: i64   = 11;
const E_INDENT: i64      = 12;
const E_UNCLOSED: i64    = 13;
const E_TAG: i64         = 14;
const E_DATETIME: i64    = 15;
const E_MEMORY: i64      = 16;
const E_ALIAS: i64       = 17;
const E_UNSUPPORTED: i64 = 18;
const E_READ: i64        = 19;

func describe[code: i64] return[str] {
    if[code == E_NONE] { return "no error"; };
    if[code == E_END] { return "unexpected end of input"; };
    if[code == E_CHAR] { return "unexpected character"; };
    if[code == E_ESCAPE] { return "invalid escape sequence"; };
    if[code == E_NUMBER] { return "invalid number"; };
    if[code == E_UTF8] { return "invalid UTF-8"; };
    if[code == E_TRAILING] { return "trailing characters after the document"; };
    if[code == E_DUPLICATE] { return "duplicate key"; };
    if[code == E_DEPTH] { return "nesting too deep"; };
    if[code == E_CONTROL] { return "control character not allowed here"; };
    if[code == E_KEY] { return "invalid key"; };
    if[code == E_REDEFINED] { return "table or key defined twice"; };
    if[code == E_INDENT] { return "bad indentation"; };
    if[code == E_UNCLOSED] { return "unclosed construct"; };
    if[code == E_TAG] { return "mismatched or malformed tag"; };
    if[code == E_DATETIME] { return "invalid date or time"; };
    if[code == E_MEMORY] { return "out of memory"; };
    if[code == E_ALIAS] { return "unknown alias"; };
    if[code == E_UNSUPPORTED] { return "unsupported construct"; };
    if[code == E_READ] { return "the input could not be read"; };
    return "unknown error";
}

// 1-based line of byte offset off
func line_of[src: str, off: i64] return[i64] {
    mut line: i64 = 1;
    over[i = 0 until src.len] {
        if[i as i64 >= off] {
            return line;
        };
        if[src[i] == 10] {
            set line += 1;
        };
    };
    return line;
}

// 1-based column (in bytes) of byte offset off
func column_of[src: str, off: i64] return[i64] {
    mut col: i64 = 1;
    over[i = 0 until src.len] {
        if[i as i64 >= off] {
            return col;
        };
        if[src[i] == 10] {
            set col = 1;
        } else {
            set col += 1;
        };
    };
    return col;
}

func hex_value[c: u8] return[i64] {
    if[c >= 48 && c <= 57] { return (c - 48) as i64; };
    if[c >= 97 && c <= 102] { return (c - 87) as i64; };
    if[c >= 65 && c <= 70] { return (c - 55) as i64; };
    return NONE;
}

// k hex digits at src[i] as a number, or NONE when short or not all hex
func hex_run[src: str, i: i64, k: i64] return[i64] {
    if[i + k > src.len as i64] {
        return NONE;
    };
    mut v: i64 = 0;
    over[j = 0 until k] {
        expr h = hex_value[src[i + j]];
        if[h < 0] {
            return NONE;
        };
        set v = v * 16 + h;
    };
    return v;
}

// Decimal text -> f64, correctly rounded (std::core::floatconv); `_`
// between digits is skipped when allow_underscore (TOML).
func parse_float[s: str, allow_underscore: bool] return[f64!strings::ParseError] {
    return floatconv::parse_f64_with[s, allow_underscore];
}

// ---- scanning state shared by the parsers --------------------------------------------------

// The read position (store parameters are passed by reference, so parser
// functions advance one cursor between them).
store cursor {
    mut pos:   i64;
    mut depth: i64;
}

func cursor_new[] return[cursor] {
    return cursor[pos = 0, depth = 0];
}

// how deep arrays/tables may nest before a parser gives up (E_DEPTH)
const MAX_DEPTH: i64 = 512;

// Length of the well-formed UTF-8 sequence starting at src[i] (1..4), or 0
// when the bytes there are not valid UTF-8 (overlongs, surrogates and
// values past U+10FFFF rejected).
func utf8_len_at[src: str, i: i64] return[i64] {
    expr n = src.len as i64;
    expr c = src[i] as i64;
    if[c < 0x80] {
        return 1;
    };
    mut need: i64 = 0;
    mut lo: i64   = 0x80;
    mut hi: i64   = 0xBF;
    if[c >= 0xC2 && c <= 0xDF] {
        set need = 1;
    } else if[c == 0xE0] {
        set need = 2;
        set lo   = 0xA0;
    } else if[c == 0xED] {
        set need = 2;
        set hi   = 0x9F;
    } else if[(c >= 0xE1 && c <= 0xEC) || c == 0xEE || c == 0xEF] {
        set need = 2;
    } else if[c == 0xF0] {
        set need = 3;
        set lo   = 0x90;
    } else if[c >= 0xF1 && c <= 0xF3] {
        set need = 3;
    } else if[c == 0xF4] {
        set need = 3;
        set hi   = 0x8F;
    } else {
        return 0;
    };
    if[i + need > n - 1] {
        return 0;
    };
    expr c1 = src[i + 1] as i64;
    if[c1 < lo || c1 > hi] {
        return 0;
    };
    over[k = 2 until need + 1] {
        expr ck = src[i + k] as i64;
        if[ck < 0x80 || ck > 0xBF] {
            return 0;
        };
    };
    return need + 1;
}

// ---- number text -----------------------------------------------------------------------------

// f64 -> the shortest text that reads back as it (std::core::floatconv);
// buf needs at least 32 bytes. The byte count.
func format_float[buf: mut slice[u8], v: f64] return[i64] {
    return floatconv::format_f64[buf, v];
}

// the code point of the UTF-8 sequence at src[i] (utf8_len_at bytes long);
// -1 when the bytes there are not valid UTF-8
func utf8_decode[src: str, i: i64] return[i64] {
    expr k = utf8_len_at[src, i];
    if[k == 0] {
        return NONE;
    };
    expr c = src[i] as i64;
    if[k == 1] {
        return c;
    };
    mut cp: i64 = 0;
    if[k == 2] {
        set cp = c & 0x1F;
    } else if[k == 3] {
        set cp = c & 0x0F;
    } else {
        set cp = c & 0x07;
    };
    over[j = 1 until k] {
        set cp = (cp << 6) | ((src[i + j] as i64) & 0x3F);
    };
    return cp;
}
