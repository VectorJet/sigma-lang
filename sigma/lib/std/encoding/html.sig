/*
 * std/encoding/html — a forgiving HTML5 tokenizer (the tokenization stage of
 * the WHATWG parser, without tree construction), for web extraction and
 * HTML-to-Markdown conversion. It never fails: malformed markup becomes
 * text or bogus comments, as browsers treat it.
 *
 *   mut tz = html::tokenizer_new[heap::default_allocator[]];
 *   mut t  = html::token_new[];
 *   limit[tz.next[page, t]] {
 *       if[t.kind == html::START && tz.name_is[page, t, "a"]] {
 *           expr i = tz.attr[page, t, "href"];          // -1 when absent
 *           if[i >= 0] { io::print[tz.attr_value[page, i], "\n"]; };   // raw
 *       };
 *       if[t.kind == html::TEXT] { html::unescape_into[tz.text[page, t], b, false]?; };
 *   };
 *   tz.deinit[];
 *
 * Tokens are spans of the input (which the caller keeps): no copies are made.
 * TEXT, START, END, COMMENT, DOCTYPE and CDATA kinds. Text inside <script>,
 * <style>, <xmp>, <iframe>, <noembed>, <noframes> and <plaintext> is raw
 * (t.raw true: do not unescape); <title> and <textarea> text is RCDATA (tags
 * are not recognised, character references are). Tag and attribute names
 * keep their source case; compare with name_is / attr, which ignore ASCII
 * case. A tag's attributes are valid until the next call to next[].
 *
 * Character references: decimal and hex numeric ones (with the WHATWG C1
 * remapping and U+FFFD for invalid code points) and the common named ones
 * (see NAMES below); unknown names are left as written.
 */
mode[functional];

use[std::alloc::allocator];
use[std::alloc::heap];
use[std::core::strings];
use[std::collections::vector];
use[std::collections::text];

const TEXT: i64    = 1;
const START: i64   = 2;
const END: i64     = 3;
const COMMENT: i64 = 4;
const DOCTYPE: i64 = 5;
const CDATA: i64   = 6;

// what the text after a start tag is
const MODE_DATA: i64      = 0;
const MODE_RAWTEXT: i64   = 1;
const MODE_RCDATA: i64    = 2;
const MODE_PLAINTEXT: i64 = 3;

store token {
    mut kind:         i64;
    mut start:        i64; // the whole token's span in the input
    mut end:          i64;
    mut ns:           i64; // tag name, or the text / comment / doctype body
    mut ne:           i64;
    mut self_closing: bool;
    mut raw:          bool; // TEXT whose character references must not be decoded
    mut nattr:        i64;
}

func token_new[] return[token] {
    return token[kind = 0, start = 0, end = 0, ns = 0, ne = 0, self_closing = false, raw = false, nattr = 0];
}

private func html_ws[c: u8] return[bool] {
    return c == 32 || c == 9 || c == 10 || c == 12 || c == 13;
}

private func is_alpha[c: u8] return[bool] {
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
}

private func lower[c: u8] return[u8] {
    if[c >= 65 && c <= 90] {
        return c + 32;
    };
    return c;
}

// does s at `at` start with the lowercase ASCII word w, ignoring case?
private func at_fold[s: str, at: i64, w: str] return[bool] {
    expr n = strings::len[w];
    if[at + n > strings::len[s]] {
        return false;
    };
    over[i = 0 until n] {
        if[lower[s[at + i]] != w[i]] {
            return false;
        };
    };
    return true;
}

private func find_from[s: str, at: i64, w: str] return[i64] {
    expr n = strings::len[s];
    expr m = strings::len[w];
    mut i  = at;
    limit[i + m <= n] {
        if[s[i] == w[0] && strings::equal[s[i until i + m] as str, w]] {
            return i;
        };
        set i += 1;
    };
    return -1;
}

store tokenizer {
    mut pos:    i64;
    mut mode:   i64;
    mut until:  vector::vector[u8];  // the lowercase tag name that ends RAWTEXT/RCDATA
    mut attrs:  vector::vector[i64]; // 4 per attribute: name start/end, value start/end (-1: no value)
    mut quoted: vector::vector[bool];
    mut fail:   bool;                // out of memory once: the rest is one text token

    op deinit[self: tokenizer] {
        self.until.deinit[];
        self.attrs.deinit[];
        self.quoted.deinit[];
    }

    // start over (a new input)
    op reset[self: tokenizer] {
        set self.pos  = 0;
        set self.mode = MODE_DATA;
        set self.fail = false;
        self.until.clear[];
        self.attrs.clear[];
        self.quoted.clear[];
    }

    // the next token of s into t; false at the end
    op next[self: tokenizer, s: str, t: token] return[bool] {
        expr n             = strings::len[s];
        set t.self_closing = false;
        set t.raw          = false;
        set t.nattr        = 0;
        self.attrs.clear[];
        self.quoted.clear[];
        if[self.pos >= n] {
            return false;
        };
        expr p      = self.pos;
        set t.start = p;
        if[self.fail || self.mode == MODE_PLAINTEXT] {
            set t.kind   = TEXT;
            set t.raw    = self.mode == MODE_PLAINTEXT;
            set t.ns     = p;
            set t.ne     = n;
            set t.end    = n;
            set self.pos = n;
            return true;
        };
        if[self.mode != MODE_DATA] {
            // up to </name (ws, / or >), or the end
            mut i = p;
            limit[i < n] {
                if[s[i] == 60 && i + 1 < n && s[i + 1] == 47 && self.closes[s, i + 2]] {
                    break;
                };
                set i += 1;
            };
            set t.raw     = self.mode == MODE_RAWTEXT;
            set self.mode = MODE_DATA;
            if[i > p] {
                set t.kind   = TEXT;
                set t.ns     = p;
                set t.ne     = i;
                set t.end    = i;
                set self.pos = i;
                return true;
            };
            set t.raw = false;
        };
        if[s[p] != 60] {
            mut i = p + 1;
            limit[i < n && !(s[i] == 60 && self.markup_at[s, i])] {
                set i += 1;
            };
            set t.kind   = TEXT;
            set t.ns     = p;
            set t.ne     = i;
            set t.end    = i;
            set self.pos = i;
            return true;
        };
        if[!self.markup_at[s, p]] {
            // a lone '<': text up to the next markup
            mut i = p + 1;
            limit[i < n && !(s[i] == 60 && self.markup_at[s, i])] {
                set i += 1;
            };
            set t.kind   = TEXT;
            set t.ns     = p;
            set t.ne     = i;
            set t.end    = i;
            set self.pos = i;
            return true;
        };
        expr c = s[p + 1];
        if[c == 33] {
            return self.bang[s, t];
        };
        if[c == 63] {
            // <? ... > is a bogus comment
            self.bogus[s, t, p + 1];
            return true;
        };
        if[c == 47] {
            if[p + 2 < n && s[p + 2] == 62] {
                // </> is dropped
                set self.pos = p + 3;
                return self.next[s, t];
            };
            if[!is_alpha[s[p + 2]]] {
                self.bogus[s, t, p + 2];
                return true;
            };
            mut i = p + 2;
            limit[i < n && !html_ws[s[i]] && s[i] != 47 && s[i] != 62] {
                set i += 1;
            };
            set t.kind = END;
            set t.ns   = p + 2;
            set t.ne   = i;
            // end tags may carry (ignored) attributes
            self.attributes[s, t, i];
            set t.nattr = 0;
            self.attrs.clear[];
            self.quoted.clear[];
            return true;
        };
        // a start tag
        mut i = p + 1;
        limit[i < n && !html_ws[s[i]] && s[i] != 47 && s[i] != 62] {
            set i += 1;
        };
        set t.kind = START;
        set t.ns   = p + 1;
        set t.ne   = i;
        self.attributes[s, t, i];
        self.enter[s, t];
        return true;
    }

    // could s[at] == '<' open markup (a tag, end tag, comment, ...)?
    internal op markup_at[self: tokenizer, s: str, at: i64] return[bool] {
        if[at + 1 >= strings::len[s]] {
            return false;
        };
        expr c = s[at + 1];
        return is_alpha[c] || c == 47 || c == 33 || c == 63;
    }

    internal op closes[self: tokenizer, s: str, at: i64] return[bool] {
        expr m = self.until.count[];
        if[at + m > strings::len[s]] {
            return false;
        };
        over[k = 0 until m] {
            if[lower[s[at + k]] != self.until.get[k]] {
                return false;
            };
        };
        if[at + m == strings::len[s]] {
            return true;
        };
        expr c = s[at + m];
        return html_ws[c] || c == 47 || c == 62;
    }

    // <!-- -->, <!DOCTYPE>, <![CDATA[ ]]>, else a bogus comment
    internal op bang[self: tokenizer, s: str, t: token] return[bool] {
        expr p = t.start;
        expr n = strings::len[s];
        if[p + 3 < n && s[p + 2] == 45 && s[p + 3] == 45] {
            set t.kind = COMMENT;
            set t.ns   = p + 4;
            // <!--> and <!---> are empty comments
            if[p + 4 < n && s[p + 4] == 62] {
                set t.ne     = p + 4;
                set t.end    = p + 5;
                set self.pos = t.end;
                return true;
            };
            if[p + 5 < n && s[p + 4] == 45 && s[p + 5] == 62] {
                set t.ne     = p + 4;
                set t.end    = p + 6;
                set self.pos = t.end;
                return true;
            };
            mut e           = find_from[s, p + 4, "-->"];
            mut close       = 3;
            expr bang_close = find_from[s, p + 4, "--!>"];
            if[bang_close >= 0 && (e < 0 || bang_close < e)] {
                set e     = bang_close;
                set close = 4;
            };
            if[e < 0] {
                set t.ne  = n;
                set t.end = n;
            } else {
                set t.ne  = e;
                set t.end = e + close;
            };
            set self.pos = t.end;
            return true;
        };
        if[at_fold[s, p + 2, "doctype"]] {
            mut i = p + 9;
            limit[i < n && html_ws[s[i]]] {
                set i += 1;
            };
            mut e = i;
            limit[e < n && s[e] != 62] {
                set e += 1;
            };
            set t.kind = DOCTYPE;
            set t.ns   = i;
            set t.ne   = e;
            mut te     = e;
            if[e < n] { set te = e + 1; };
            set t.end    = te;
            set self.pos = te;
            return true;
        };
        if[p + 9 <= n && strings::equal[s[p + 2 until p + 9] as str, "[CDATA["]] {
            expr e     = find_from[s, p + 9, "]]>"];
            set t.kind = CDATA;
            set t.ns   = p + 9;
            if[e < 0] {
                set t.ne  = n;
                set t.end = n;
            } else {
                set t.ne  = e;
                set t.end = e + 3;
            };
            set self.pos = t.end;
            return true;
        };
        self.bogus[s, t, p + 2];
        return true;
    }

    internal op bogus[self: tokenizer, s: str, t: token, from: i64] {
        expr n = strings::len[s];
        mut e  = from;
        limit[e < n && s[e] != 62] {
            set e += 1;
        };
        set t.kind = COMMENT;
        set t.ns   = from;
        set t.ne   = e;
        mut te     = e;
        if[e < n] { set te = e + 1; };
        set t.end    = te;
        set self.pos = te;
    }

    // attributes from `at` to the tag's '>' (or the end), then t.end
    internal op attributes[self: tokenizer, s: str, t: token, at: i64] {
        expr n = strings::len[s];
        mut i  = at;
        limit[i < n] {
            limit[i < n && (html_ws[s[i]] || (s[i] == 47 && !(i + 1 < n && s[i + 1] == 62)))] {
                set i += 1;
            };
            if[i >= n] {
                break;
            };
            if[s[i] == 62] {
                set i += 1;
                break;
            };
            if[s[i] == 47] {
                // "/>"
                set t.self_closing = true;
                set i += 2;
                break;
            };
            expr ns = i;
            set i += 1; // a first '=' is part of the name
            limit[i < n && !html_ws[s[i]] && s[i] != 47 && s[i] != 62 && s[i] != 61] {
                set i += 1;
            };
            expr ne = i;
            mut j   = i;
            limit[j < n && html_ws[s[j]]] {
                set j += 1;
            };
            mut vs = -1;
            mut ve = -1;
            mut q  = false;
            if[j < n && s[j] == 61] {
                set j += 1;
                limit[j < n && html_ws[s[j]]] {
                    set j += 1;
                };
                if[j < n && (s[j] == 34 || s[j] == 39)] {
                    expr qc = s[j];
                    set vs  = j + 1;
                    set j   = vs;
                    limit[j < n && s[j] != qc] {
                        set j += 1;
                    };
                    set ve = j;
                    set q  = true;
                    if[j < n] {
                        set j += 1;
                    };
                } else {
                    set vs = j;
                    limit[j < n && !html_ws[s[j]] && s[j] != 62] {
                        set j += 1;
                    };
                    set ve = j;
                };
                set i = j;
            };
            if[!self.fail] {
                expr ok = self.push_attr[ns, ne, vs, ve, q];
                if[ok] {
                    set t.nattr += 1;
                };
            };
        };
        set t.end    = i;
        set self.pos = i;
    }

    internal op push_attr[self: tokenizer, ns: i64, ne: i64, vs: i64, ve: i64, q: bool] return[bool] {
        match self.attrs.push[ns] { Ok[_] => {}, Err[e] => { set self.fail = true; return false; }, };
        match self.attrs.push[ne] { Ok[_] => {}, Err[e] => { set self.fail = true; return false; }, };
        match self.attrs.push[vs] { Ok[_] => {}, Err[e] => { set self.fail = true; return false; }, };
        match self.attrs.push[ve] { Ok[_] => {}, Err[e] => { set self.fail = true; return false; }, };
        match self.quoted.push[q] { Ok[_] => {}, Err[e] => { set self.fail = true; return false; }, };
        return true;
    }

    // after a start tag: does a raw-text element begin?
    internal op enter[self: tokenizer, s: str, t: token] {
        if[t.self_closing] {
            return;
        };
        mut m = MODE_DATA;
        if[self.name_is[s, t, "script"] || self.name_is[s, t, "style"] || self.name_is[s, t, "xmp"] ||
            self.name_is[s, t, "iframe"] || self.name_is[s, t, "noembed"] || self.name_is[s, t, "noframes"]] {
            set m = MODE_RAWTEXT;
        };
        if[self.name_is[s, t, "title"] || self.name_is[s, t, "textarea"]] {
            set m = MODE_RCDATA;
        };
        if[self.name_is[s, t, "plaintext"]] {
            set m = MODE_PLAINTEXT;
        };
        if[m == MODE_DATA] {
            return;
        };
        self.until.clear[];
        over[k = t.ns until t.ne] {
            match self.until.push[lower[s[k]]] {
                Ok[_] => {},
                Err[e] => { set self.fail = true; return; },
            };
        };
        set self.mode = m;
    }

    // the tag name (source case), or the text / comment / doctype body
    op text[self: tokenizer, s: str, t: token] return[str] {
        return s[t.ns until t.ne] as str;
    }

    op name[self: tokenizer, s: str, t: token] return[str] {
        return s[t.ns until t.ne] as str;
    }

    // is t's tag name w (lowercase ASCII), ignoring case?
    op name_is[self: tokenizer, s: str, t: token, w: str] return[bool] {
        return t.ne - t.ns == strings::len[w] && at_fold[s, t.ns, w];
    }

    op attr_name[self: tokenizer, s: str, i: i64] return[str] {
        return s[self.attrs.get[4 * i] until self.attrs.get[4 * i + 1]] as str;
    }

    // the attribute's value as written (unescape it for use); "" when it has none
    op attr_value[self: tokenizer, s: str, i: i64] return[str] {
        expr vs = self.attrs.get[4 * i + 2];
        if[vs < 0] {
            return "";
        };
        return s[vs until self.attrs.get[4 * i + 3]] as str;
    }

    op attr_has_value[self: tokenizer, i: i64] return[bool] {
        return self.attrs.get[4 * i + 2] >= 0;
    }

    // the index of the first attribute named w (lowercase ASCII), or -1
    op attr[self: tokenizer, s: str, t: token, w: str] return[i64] {
        over[i = 0 until t.nattr] {
            expr ns = self.attrs.get[4 * i];
            expr ne = self.attrs.get[4 * i + 1];
            if[ne - ns == strings::len[w] && at_fold[s, ns, w]] {
                return i;
            };
        };
        return -1;
    }
}

func tokenizer_new[a: allocator::allocator] return[tokenizer] {
    return tokenizer[
        pos = 0,
        mode = MODE_DATA,
        until = vector::vector_new[u8][a],
        attrs = vector::vector_new[i64][a],
        quoted = vector::vector_new[bool][a],
        fail = false,
    ];
}

// is the element void (it has no end tag: <br>, <img>, ...)?
func is_void[name: str] return[bool] {
    expr n = strings::len[name];
    if[n < 2 || n > 6] {
        return false;
    };
    mut buf: array[u8, 6];
    over[i = 0 until n] {
        set buf[i] = lower[name[i]];
    };
    expr w = buf[0 until n] as str;
    return strings::equal[w, "area"] || strings::equal[w, "base"] || strings::equal[w, "br"] ||
        strings::equal[w, "col"] || strings::equal[w, "embed"] || strings::equal[w, "hr"] ||
        strings::equal[w, "img"] || strings::equal[w, "input"] || strings::equal[w, "link"] ||
        strings::equal[w, "meta"] || strings::equal[w, "source"] || strings::equal[w, "track"] ||
        strings::equal[w, "wbr"];
}

// --- character references ---------------------------------------------------

// name, code point; the first block also works without ';' (legacy)
expr LEGACY: array[str, 7]    = ["amp", "lt", "gt", "quot", "nbsp", "copy", "reg"];
expr LEGACY_CP: array[i64, 7] = [38, 60, 62, 34, 160, 169, 174];

expr NAMES: array[str, 96] = [
    "amp",
    "lt",
    "gt",
    "quot",
    "apos",
    "nbsp",
    "copy",
    "reg",
    "trade",
    "hellip",
    "mdash",
    "ndash",
    "lsquo",
    "rsquo",
    "sbquo",
    "ldquo",
    "rdquo",
    "bdquo",
    "bull",
    "middot",
    "laquo",
    "raquo",
    "lsaquo",
    "rsaquo",
    "times",
    "divide",
    "deg",
    "plusmn",
    "para",
    "sect",
    "euro",
    "pound",
    "yen",
    "cent",
    "curren",
    "iexcl",
    "iquest",
    "shy",
    "macr",
    "acute",
    "micro",
    "cedil",
    "ordf",
    "ordm",
    "sup1",
    "sup2",
    "sup3",
    "frac14",
    "frac12",
    "frac34",
    "not",
    "brvbar",
    "uml",
    "dagger",
    "Dagger",
    "permil",
    "prime",
    "Prime",
    "larr",
    "rarr",
    "uarr",
    "darr",
    "harr",
    "lArr",
    "rArr",
    "hArr",
    "ne",
    "le",
    "ge",
    "minus",
    "infin",
    "asymp",
    "equiv",
    "sum",
    "prod",
    "radic",
    "alpha",
    "beta",
    "gamma",
    "delta",
    "pi",
    "sigma",
    "Sigma",
    "lambda",
    "mu",
    "omega",
    "Omega",
    "thinsp",
    "ensp",
    "emsp",
    "zwnj",
    "zwj",
    "lrm",
    "rlm",
    "check",
    "star",
];

expr NAME_CP: array[i64, 96] = [
    38,
    60,
    62,
    34,
    39,
    160,
    169,
    174,
    8482,
    8230,
    8212,
    8211,
    8216,
    8217,
    8218,
    8220,
    8221,
    8222,
    8226,
    183,
    171,
    187,
    8249,
    8250,
    215,
    247,
    176,
    177,
    182,
    167,
    8364,
    163,
    165,
    162,
    164,
    161,
    191,
    173,
    175,
    180,
    181,
    184,
    170,
    186,
    185,
    178,
    179,
    188,
    189,
    190,
    172,
    166,
    168,
    8224,
    8225,
    8240,
    8242,
    8243,
    8592,
    8594,
    8593,
    8595,
    8596,
    8656,
    8658,
    8660,
    8800,
    8804,
    8805,
    8722,
    8734,
    8776,
    8801,
    8721,
    8719,
    8730,
    945,
    946,
    947,
    948,
    960,
    963,
    931,
    955,
    956,
    969,
    937,
    8201,
    8194,
    8195,
    8204,
    8205,
    8206,
    8207,
    10003,
    9734,
];

// Windows-1252 meanings of &#128; .. &#159; (WHATWG numeric reference fix-ups)
expr C1: array[i64, 32] = [
    8364,
    129,
    8218,
    402,
    8222,
    8230,
    8224,
    8225,
    710,
    8240,
    352,
    8249,
    338,
    141,
    381,
    143,
    144,
    8216,
    8217,
    8220,
    8221,
    8226,
    8211,
    8212,
    732,
    8482,
    353,
    8250,
    339,
    157,
    382,
    376,
];

// the UTF-8 bytes of code point cp into buf (4 bytes); the length
func utf8_encode[cp: i64, buf: mut slice[u8]] return[i64] {
    if[cp < 128] {
        set buf[0] = cp as u8;
        return 1;
    };
    if[cp < 2048] {
        set buf[0] = (192 | (cp >> 6)) as u8;
        set buf[1] = (128 | (cp & 63)) as u8;
        return 2;
    };
    if[cp < 65536] {
        set buf[0] = (224 | (cp >> 12)) as u8;
        set buf[1] = (128 | ((cp >> 6) & 63)) as u8;
        set buf[2] = (128 | (cp & 63)) as u8;
        return 3;
    };
    set buf[0] = (240 | (cp >> 18)) as u8;
    set buf[1] = (128 | ((cp >> 12) & 63)) as u8;
    set buf[2] = (128 | ((cp >> 6) & 63)) as u8;
    set buf[3] = (128 | (cp & 63)) as u8;
    return 4;
}

private func fix_cp[cp: i64] return[i64] {
    if[cp == 0 || cp > 1114111 || (cp >= 55296 && cp <= 57343)] {
        return 65533;
    };
    if[cp >= 128 && cp <= 159] {
        return C1[cp - 128];
    };
    return cp;
}

private func is_alnum[c: u8] return[bool] {
    return is_alpha[c] || (c >= 48 && c <= 57);
}

// the reference at s[at] == '&': its code point, and its length into len[0];
// -1 when it is not one (the '&' is literal)
func reference_at[s: str, at: i64, in_attr: bool, len: mut slice[i64]] return[i64] {
    expr n = strings::len[s];
    if[at + 1 >= n] {
        return -1;
    };
    if[s[at + 1] == 35] {
        mut i   = at + 2;
        mut hex = false;
        if[i < n && (s[i] == 120 || s[i] == 88)] {
            set hex = true;
            set i += 1;
        };
        expr ds = i;
        mut cp  = 0;
        limit[i < n] {
            expr c = s[i];
            mut v  = -1;
            if[c >= 48 && c <= 57] { set v = (c as i64) - 48; };
            if[hex && c >= 97 && c <= 102] { set v = (c as i64) - 87; };
            if[hex && c >= 65 && c <= 70] { set v = (c as i64) - 55; };
            if[v < 0] {
                break;
            };
            if[cp <= 1114111] {
                if[hex] { set cp = cp * 16 + v; } else { set cp = cp * 10 + v; };
            };
            set i += 1;
        };
        if[i == ds] {
            return -1;
        };
        if[i < n && s[i] == 59] {
            set i += 1;
        };
        set len[0] = i - at;
        return fix_cp[cp];
    };
    mut e = at + 1;
    limit[e < n && is_alnum[s[e]] && e - at <= 32] {
        set e += 1;
    };
    expr word = s[at + 1 until e] as str;
    if[e < n && s[e] == 59] {
        over[k = 0 until 96] {
            if[strings::equal[word, NAMES[k]]] {
                set len[0] = e + 1 - at;
                return NAME_CP[k];
            };
        };
    };
    // legacy names without ';' (longest prefix), not inside attribute words
    mut best = -1;
    mut blen = 0;
    over[k = 0 until 7] {
        expr w = LEGACY[k];
        expr m = strings::len[w];
        if[at + 1 + m <= n && m > blen && strings::equal[s[at + 1 until at + 1 + m] as str, w]] {
            set best = k;
            set blen = m;
        };
    };
    if[best < 0] {
        return -1;
    };
    expr after = at + 1 + blen;
    if[after < n && s[after] == 59] {
        set len[0] = blen + 2;
        return LEGACY_CP[best];
    };
    if[in_attr && after < n && (is_alnum[s[after]] || s[after] == 61)] {
        return -1;
    };
    set len[0] = blen + 1;
    return LEGACY_CP[best];
}

// s with its character references decoded, appended to out. in_attr: the
// attribute-value rules for legacy references ("&copy=1" stays as written)
func unescape_into[s: str, out: inout text::builder, in_attr: bool] return[i64!heap::AllocError] {
    expr n  = strings::len[s];
    mut i   = 0;
    mut run = 0;
    mut len: array[i64, 1];
    mut buf: array[u8, 4];
    limit[i < n] {
        if[s[i] != 38] {
            set i += 1;
            continue;
        };
        expr cp = reference_at[s, i, in_attr, len[..]];
        if[cp < 0] {
            set i += 1;
            continue;
        };
        out.append[s[run until i] as str]?;
        expr k = utf8_encode[cp, buf[..]];
        out.append[buf[0 until k] as str]?;
        set i += len[0];
        set run = i;
    };
    out.append[s[run until n] as str]?;
    return Ok[0];
}

// s decoded as a fresh heap string
func unescape[s: str, in_attr: bool] return[own str!heap::AllocError] {
    mut b = text::builder_new[heap::default_allocator[]];
    match unescape_into[s, b, in_attr] {
        Ok[_] => {},
        Err[e] => {
            b.release[];
            return Err[e];
        },
    };
    expr r = b.to_owned[];
    b.release[];
    return r;
}

// s with & < > " ' escaped, appended to out (safe in text and quoted attributes)
func escape_into[s: str, out: inout text::builder] return[i64!heap::AllocError] {
    expr n  = strings::len[s];
    mut run = 0;
    over[i = 0 until n] {
        expr c  = s[i];
        mut rep = "";
        if[c == 38] { set rep = "&amp;"; };
        if[c == 60] { set rep = "&lt;"; };
        if[c == 62] { set rep = "&gt;"; };
        if[c == 34] { set rep = "&quot;"; };
        if[c == 39] { set rep = "&#39;"; };
        if[strings::len[rep] > 0] {
            out.append[s[run until i] as str]?;
            out.append[rep]?;
            set run = i + 1;
        };
    };
    out.append[s[run until n] as str]?;
    return Ok[0];
}
