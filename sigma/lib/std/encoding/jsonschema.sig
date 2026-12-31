/*
 * std/encoding/jsonschema — check a JSON value against a JSON Schema, both
 * parsed with std::encoding::json.
 *
 *   mut why = jsonschema::report_new[];
 *   if[!jsonschema::validate[schema, sroot, args, aroot, why]] {
 *       io::print[why.path[], ": ", why.reason[], "\n"];
 *   };
 *
 * Checked: type, properties, required, additionalProperties, items, enum,
 * const, minimum, maximum, exclusiveMinimum, exclusiveMaximum, minLength,
 * maxLength (in code points), minItems, maxItems, allOf, anyOf, oneOf and
 * not; true and false as schemas. Other keywords ($ref, pattern, format
 * among them) are ignored, so a value can pass that they would refuse.
 */

mode[functional];

use[std::core::strings];
use[std::encoding::document];

const PATH_MAX: i64  = 256;
const DEPTH_MAX: i64 = 64;

store Report {
    mut at:    array[u8, 256]; // where the failure was: a.b[2].c
    mut len:   i64;
    mut why:   i64;
    mut quiet: i64; // inside anyOf and friends: record nothing

    // where the value failed, "" for the value itself
    op path[self: inout Report] return[str from self] {
        return self.at[0 until self.len] as str;
    }

    op reason[self: inout Report] return[str] {
        match self.why {
            0 => { return "valid"; },
            1 => { return "wrong type"; },
            2 => { return "missing required property"; },
            3 => { return "property not allowed"; },
            4 => { return "not one of the allowed values"; },
            5 => { return "number out of range"; },
            6 => { return "wrong length"; },
            7 => { return "matches no alternative"; },
            8 => { return "matches more than one alternative"; },
            9 => { return "matches what it must not"; },
            10 => { return "nothing is allowed here"; },
            _ => { return "nested too deeply"; },
        };
    }

    private op push[self: inout Report, c: u8] {
        if[self.len < PATH_MAX] {
            set self.at[self.len] = c;
            set self.len += 1;
        };
    }

    private op push_name[self: inout Report, name: str] {
        if[self.len > 0] {
            self.push[46];
        };
        over[i = 0 until name.len] {
            self.push[name[i]];
        };
    }

    private op push_index[self: inout Report, i: i64] {
        mut digits: array[u8, 24];
        expr k = strings::write_i64[digits[..], i];
        self.push[91];
        over[j = 0 until k] {
            self.push[digits[j]];
        };
        self.push[93];
    }

    private op fail[self: inout Report, why: i64] return[bool] {
        if[self.quiet == 0 && self.why == 0] {
            set self.why = why;
        };
        return false;
    }
}

func report_new[] return[Report] {
    mut at: array[u8, 256];
    over[i = 0 until 256] {
        set at[i] = 0;
    };
    return Report[at = at, len = 0, why = 0, quiet = 0];
}

// whether value node v of d satisfies schema node s of sd; r says why not
func validate[
    sd: document::document,
    s: i64,
    d: document::document,
    v: i64,
    r: inout Report,
] return[bool] {
    set r.len   = 0;
    set r.why   = 0;
    set r.quiet = 0;
    return check[sd, s, d, v, r, 0];
}

private func is_type[d: document::document, v: i64, name: str] return[bool] {
    expr k = d.kind[v];
    if[strings::equal[name, "object"]] {
        return k == document::TABLE;
    };
    if[strings::equal[name, "array"]] {
        return k == document::ARRAY;
    };
    if[strings::equal[name, "string"]] {
        return k == document::STRING;
    };
    if[strings::equal[name, "boolean"]] {
        return k == document::BOOL;
    };
    if[strings::equal[name, "null"]] {
        return k == document::NULL;
    };
    if[strings::equal[name, "number"]] {
        return k == document::INT || k == document::FLOAT;
    };
    if[strings::equal[name, "integer"]] {
        if[k == document::INT] {
            return true;
        };
        if[k != document::FLOAT] {
            return false;
        };
        expr f = d.as_float[v];
        return f == (f as i64) as f64;
    };
    return false;
}

private func number[d: document::document, n: i64] return[f64] {
    if[d.kind[n] == document::INT] {
        return d.as_int[n] as f64;
    };
    return d.as_float[n];
}

private func code_points[s: str] return[i64] {
    mut n: i64 = 0;
    over[i = 0 until s.len] {
        if[(s[i] & 192) != 128] {
            set n += 1;
        };
    };
    return n;
}

// are the two values the same JSON value?
private func same[
    ad: document::document,
    a: i64,
    bd: document::document,
    b: i64,
    depth: i64,
] return[bool] {
    if[depth > DEPTH_MAX] {
        return false;
    };
    expr ka = ad.kind[a];
    expr kb = bd.kind[b];
    if[(ka == document::INT || ka == document::FLOAT) && (kb == document::INT || kb == document::FLOAT)] {
        if[ka == document::INT && kb == document::INT] {
            return ad.as_int[a] == bd.as_int[b];
        };
        return number[ad, a] == number[bd, b];
    };
    if[ka != kb] {
        return false;
    };
    if[ka == document::STRING] {
        return strings::equal[ad.text_of[a], bd.text_of[b]];
    };
    if[ka == document::BOOL] {
        return ad.as_bool[a] == bd.as_bool[b];
    };
    if[ka == document::ARRAY] {
        if[ad.len[a] != bd.len[b]] {
            return false;
        };
        mut x = ad.first[a];
        mut y = bd.first[b];
        limit[x != document::NONE && y != document::NONE] {
            if[!same[ad, x, bd, y, depth + 1]] {
                return false;
            };
            set x = ad.next[x];
            set y = bd.next[y];
        };
        return true;
    };
    if[ka == document::TABLE] {
        if[ad.len[a] != bd.len[b]] {
            return false;
        };
        mut x = ad.first[a];
        limit[x != document::NONE] {
            expr y = bd.get[b, ad.key_of[x]];
            if[y == document::NONE || !same[ad, x, bd, y, depth + 1]] {
                return false;
            };
            set x = ad.next[x];
        };
    };
    return true;
}

// a numeric keyword of schema s holds for x; cmp: 0 >=, 1 <=, 2 >, 3 <
private func bound[sd: document::document, s: i64, key: str, x: f64, cmp: i64] return[bool] {
    expr n = sd.get[s, key];
    if[n == document::NONE || (sd.kind[n] != document::INT && sd.kind[n] != document::FLOAT)] {
        return true;
    };
    expr y = number[sd, n];
    if[cmp == 0] {
        return x >= y;
    };
    if[cmp == 1] {
        return x <= y;
    };
    if[cmp == 2] {
        return x > y;
    };
    return x < y;
}

// how many of the schemas in array `list` v satisfies, recording nothing
private func matching[
    sd: document::document,
    list: i64,
    d: document::document,
    v: i64,
    r: inout Report,
    depth: i64,
] return[i64] {
    mut n: i64 = 0;
    mut c      = sd.first[list];
    expr len   = r.len;
    set r.quiet += 1;
    limit[c != document::NONE] {
        if[check[sd, c, d, v, r, depth + 1]] {
            set n += 1;
        };
        set r.len = len;
        set c     = sd.next[c];
    };
    set r.quiet -= 1;
    return n;
}

private func check[
    sd: document::document,
    s: i64,
    d: document::document,
    v: i64,
    r: inout Report,
    depth: i64,
] return[bool] {
    if[depth > DEPTH_MAX] {
        return r.fail[11];
    };
    if[sd.kind[s] == document::BOOL] {
        if[sd.as_bool[s]] {
            return true;
        };
        return r.fail[10];
    };
    if[sd.kind[s] != document::TABLE] {
        return true;
    };

    expr t = sd.get[s, "type"];
    if[t != document::NONE] {
        mut ok = false;
        if[sd.kind[t] == document::STRING] {
            set ok = is_type[d, v, sd.text_of[t]];
        } else {
            mut c = sd.first[t];
            limit[c != document::NONE] {
                if[is_type[d, v, sd.text_of[c]]] {
                    set ok = true;
                };
                set c = sd.next[c];
            };
        };
        if[!ok] {
            return r.fail[1];
        };
    };

    expr choices = sd.get[s, "enum"];
    if[choices != document::NONE] {
        mut found = false;
        mut c     = sd.first[choices];
        limit[c != document::NONE] {
            if[same[sd, c, d, v, 0]] {
                set found = true;
            };
            set c = sd.next[c];
        };
        if[!found] {
            return r.fail[4];
        };
    };
    expr only = sd.get[s, "const"];
    if[only != document::NONE && !same[sd, only, d, v, 0]] {
        return r.fail[4];
    };

    expr k = d.kind[v];
    if[k == document::INT || k == document::FLOAT] {
        expr x = number[d, v];
        if[!bound[sd, s, "minimum", x, 0] || !bound[sd, s, "maximum", x, 1]
            || !bound[sd, s, "exclusiveMinimum", x, 2] || !bound[sd, s, "exclusiveMaximum", x, 3]] {
            return r.fail[5];
        };
    } elif[k == document::STRING] {
        expr n = code_points[d.text_of[v]] as f64;
        if[!bound[sd, s, "minLength", n, 0] || !bound[sd, s, "maxLength", n, 1]] {
            return r.fail[6];
        };
    } elif[k == document::ARRAY] {
        expr n = d.len[v] as f64;
        if[!bound[sd, s, "minItems", n, 0] || !bound[sd, s, "maxItems", n, 1]] {
            return r.fail[6];
        };
        expr items = sd.get[s, "items"];
        if[items != document::NONE] {
            mut c      = d.first[v];
            mut i: i64 = 0;
            limit[c != document::NONE] {
                expr len = r.len;
                r.push_index[i];
                if[!check[sd, items, d, c, r, depth + 1]] {
                    return false;
                };
                set r.len = len;
                set c     = d.next[c];
                set i += 1;
            };
        };
    } elif[k == document::TABLE] {
        expr required = sd.get[s, "required"];
        if[required != document::NONE] {
            mut c = sd.first[required];
            limit[c != document::NONE] {
                if[d.get[v, sd.text_of[c]] == document::NONE] {
                    if[r.quiet == 0] {
                        r.push_name[sd.text_of[c]];
                    };
                    return r.fail[2];
                };
                set c = sd.next[c];
            };
        };
        expr props = sd.get[s, "properties"];
        expr extra = sd.get[s, "additionalProperties"];
        mut c      = d.first[v];
        limit[c != document::NONE] {
            mut ps = document::NONE;
            if[props != document::NONE] {
                set ps = sd.get[props, d.key_of[c]];
            };
            expr len = r.len;
            r.push_name[d.key_of[c]];
            if[ps != document::NONE] {
                if[!check[sd, ps, d, c, r, depth + 1]] {
                    return false;
                };
            } elif[extra != document::NONE] {
                if[sd.kind[extra] == document::BOOL && !sd.as_bool[extra]] {
                    return r.fail[3];
                };
                if[!check[sd, extra, d, c, r, depth + 1]] {
                    return false;
                };
            };
            set r.len = len;
            set c     = d.next[c];
        };
    };

    expr all = sd.get[s, "allOf"];
    if[all != document::NONE] {
        mut c = sd.first[all];
        limit[c != document::NONE] {
            if[!check[sd, c, d, v, r, depth + 1]] {
                return false;
            };
            set c = sd.next[c];
        };
    };
    expr any = sd.get[s, "anyOf"];
    if[any != document::NONE && matching[sd, any, d, v, r, depth] == 0] {
        return r.fail[7];
    };
    expr one = sd.get[s, "oneOf"];
    if[one != document::NONE] {
        expr n = matching[sd, one, d, v, r, depth];
        if[n == 0] {
            return r.fail[7];
        };
        if[n > 1] {
            return r.fail[8];
        };
    };
    expr never = sd.get[s, "not"];
    if[never != document::NONE] {
        expr len = r.len;
        set r.quiet += 1;
        expr matched = check[sd, never, d, v, r, depth + 1];
        set r.quiet -= 1;
        set r.len = len;
        if[matched] {
            return r.fail[9];
        };
    };
    return true;
}
