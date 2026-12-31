/*
 * std/encoding/typed — stores to and from JSON, and their JSON Schema,
 * written by the compiler from a store's fields.
 *
 *   use[std::encoding::typed];
 *
 *   store City { mut name: str; mut people: i64; mut note: ?str; }
 *   @comptime { typed::Codec[City]; };
 *
 * makes, for City:
 *
 *   to_json_City[addr[city], addr[enc]]           // enc = typed::encoder_new[]
 *   from_json_City[addr[dec], node, addr[city]]   // dec = typed::decoder_new[]
 *   schema_City[addr[enc]]                        // a JSON Schema object
 *
 * Fields may be integers, bool, f32, f64, str, a store with a Codec of its
 * own, array[T, N] or slice[T] of those, and ?T of the non-store ones. Every
 * field must be `mut`. An optional field that is null is left out; all
 * others are required when decoding, and unknown keys are ignored. Decoded
 * str and slice fields live as long as the decoder, until its next parse.
 */

mode[functional];

use[std::alloc::arena];
use[std::alloc::heap];
use[std::collections::text];
use[std::core::strings];
use[std::encoding::document];
use[std::encoding::json];
use[std::io::writer];

// ---- the generator ---------------------------------------------------------------------------------------

export @comptime func Codec[T] return[expr] {
    expr fs    = @fields[T];
    expr me    = T;
    expr name  = me.name;
    mut enc    = @ast {};
    mut sch    = @ast {};
    mut req    = @ast {};
    mut dec    = @ast {};
    mut i: i64 = 0;
    limit[i < fs.len][i += 1] {
        expr f  = fs[i].name;
        expr ft = fs[i].type;
        // the field's shape, and the type of the values in it
        expr k = ft.kind;
        mut t  = fs[i].type;
        mut x  = @ast { v.(f) };
        if[k == "union"] {
            set t = fs[i].type.elem;
            set x = @ast { v.(f) as (t) };
        } elif[k == "array" || k == "slice"] {
            set t = fs[i].type.elem;
            set x = @ast { v.(f)[j] };
        };
        // how one value is written and described, and read from the node the
        // decoder is at. Fragments share no locals, so values are reached
        // through e, d and v.
        if[k == "array" || k == "slice"] {
            set x = @ast { v.(f)[e.at] };
        };
        expr _sn  = t.name;
        expr kind = t.kind;
        mut put   = @ast {};
        mut shape = @ast {};
        mut get   = @ast {};
        if[kind == "str"] {
            set put   = @ast { e.str_value[x]; };
            set shape = @ast { e.scalar["string"]; };
            set get   = @ast { d.take_str[] };
        } elif[kind == "bool"] {
            set put   = @ast { e.bool_value[x]; };
            set shape = @ast { e.scalar["boolean"]; };
            set get   = @ast { d.take_bool[] };
        } elif[kind == "int"] {
            expr bits = t.bits;
            set put   = @ast { e.int_value[x as i64]; };
            if[t.signed] {
                set shape = @ast { e.integer[true]; };
                set get   = @ast { d.take_int[bits, true] as (t) };
            } else {
                set shape = @ast { e.integer[false]; };
                set get   = @ast { d.take_int[bits, false] as (t) };
            };
        } elif[kind == "float"] {
            set put   = @ast { e.float_value[x as f64]; };
            set shape = @ast { e.scalar["number"]; };
            set get   = @ast { d.take_float[] as (t) };
        } elif[kind == "store" && k != "union"] {
            set put   = @ast { to_json_(_sn)[addr[x], e]; };
            set shape = @ast { schema_(_sn)[e]; };
        } else {
            set put = @ast { typed::UNSUPPORTED_FIELD_TYPE[]; };
        };
        if[k == "union"] {
            set enc = enc ++ @ast {
                match v.(f) {
                    null => {},
                    _ => {
                        e.key[f];
                        put;
                    },
                };
            };
            set sch = sch ++ @ast {
                e.property[f];
                shape;
            };
            set dec = dec ++ @ast {
                set v.(f) = null;
                if[d.has[n, f]] {
                    d.seek[d.field[n, f]];
                    set v.(f) = get;
                };
            };
        } elif[k == "array" || k == "slice"] {
            set enc = enc ++ @ast {
                e.key[f];
                e.open_array[];
                mut j: i64 = 0;
                limit[j < v.(f).len as i64][j += 1] {
                    e.item[];
                    set e.at = j;
                    put;
                };
                e.close_array[];
            };
            set req = req ++ @ast { e.required[f]; };
            if[k == "array"] {
                expr count = ft.len;
                set sch = sch ++ @ast {
                    e.property[f];
                    e.array_of[count];
                    shape;
                    e.raw["}"];
                };
                if[kind == "store"] {
                    set dec = dec ++ @ast {
                        expr a     = d.field[n, f];
                        expr len   = d.items[a, count];
                        mut j: i64 = 0;
                        limit[j < len][j += 1] {
                            from_json_(_sn)[d, d.item[a, j], addr[v.(f)[j]]];
                        };
                    };
                } else {
                    set dec = dec ++ @ast {
                        if[d.ok[]] {
                            expr a     = d.field[n, f];
                            expr len   = d.items[a, count];
                            mut j: i64 = 0;
                            limit[j < len][j += 1] {
                                d.seek[d.item[a, j]];
                                set v.(f)[j] = get;
                            };
                        };
                    };
                };
            } else {
                expr size = t.size;
                set sch = sch ++ @ast {
                    e.property[f];
                    e.array_of[0 - 1];
                    shape;
                    e.raw["}"];
                };
                if[kind == "store"] {
                    set dec = dec ++ @ast {
                        expr a     = d.field[n, f];
                        expr len   = d.slice_room[a, size];
                        mut items  = typed::slots[(t)][d.mem_at, len];
                        mut j: i64 = 0;
                        limit[j < len][j += 1] {
                            from_json_(_sn)[d, d.item[a, j], addr[items[j]]];
                        };
                        set v.(f) = items;
                    };
                } else {
                    set dec = dec ++ @ast {
                        expr a     = d.field[n, f];
                        expr len   = d.slice_room[a, size];
                        mut items  = typed::slots[(t)][d.mem_at, len];
                        mut j: i64 = 0;
                        limit[j < len][j += 1] {
                            d.seek[d.item[a, j]];
                            set items[j] = get;
                        };
                        set v.(f) = items;
                    };
                };
            };
        } else {
            set enc = enc ++ @ast {
                e.key[f];
                put;
            };
            set sch = sch ++ @ast {
                e.property[f];
                shape;
            };
            set req = req ++ @ast { e.required[f]; };
            if[kind == "store"] {
                set dec = dec ++ @ast {
                    if[d.ok[]] {
                        expr c = d.field[n, f];
                        if[d.ok[]] {
                            @unsafe {
                                from_json_(_sn)[d, c, addr[v.(f)]];
                            };
                        };
                    };
                };
            } else {
                set dec = dec ++ @ast {
                    if[d.ok[]] {
                        d.seek[d.field[n, f]];
                        set v.(f) = get;
                    };
                };
            };
        };
    };
    return @ast {
        func to_json_(name)[v: noescape ptr[T], e: inout typed::Encoder] {
            e.open[];
            enc;
            e.close[];
        }

        func schema_(name)[e: inout typed::Encoder] {
            e.start_schema[];
            e.raw["\"type\":\"object\",\"properties\":{"];
            e.begin_properties[];
            sch;
            e.raw["},\"required\":["];
            e.begin_required[];
            req;
            e.raw["],\"additionalProperties\":false}"];
        }

        func from_json_(name)[d: inout typed::Decoder, n: i64, v: noescape ptr[T]] return[bool] {
            if[d.object[n]] {
                dec;
            };
            return d.ok[];
        }
    };
}

// the n items at address mem as a slice of T: what a decoded slice field
// views. mem is Decoder.mem_at, room for them until the next parse.
func slots[T][mem: i64, n: i64] return[mut slice[T]] {
    @unsafe {
        return view[bitcast[mem, ptr[T]], n];
    };
}

// ---- encoding --------------------------------------------------------------------------------------------

const NOTES: i64 = 64;

store Encoder {
    mut out:      text::builder;
    mut comma:    bool;          // the next key or item needs one before it
    mut notes:    text::builder; // property descriptions: name 0 text 0 ...
    mut note_at:  i64;           // the one the next schema carries
    mut note_end: i64;
    mut full:     bool;          // memory ran out
    mut at:       i64;           // the item of the array being written

    // the JSON written so far
    op text[self: inout Encoder] return[str from self] {
        return self.out.as_str[];
    }

    op ok[self: inout Encoder] return[bool] {
        return !self.full;
    }

    // start again (the property descriptions stay)
    op clear[self: inout Encoder] {
        self.out.clear[];
        set self.comma = false;
        set self.full  = false;
    }

    // the description schema_T gives every property called `name`
    op describe[self: inout Encoder, name: str, about: str] {
        match self.notes.append[name] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
        match self.notes.append["\0"] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
        match self.notes.append[about] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
        match self.notes.append["\0"] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
    }

    op raw[self: inout Encoder, s: str] {
        match self.out.append[s] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
    }

    op str_value[self: inout Encoder, s: str] {
        mut w = writer::text_writer[addr[self.out]];
        match json::write_string[w, s] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
    }

    op int_value[self: inout Encoder, v: i64] {
        mut w = writer::text_writer[addr[self.out]];
        match json::write_int[w, v] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
    }

    op float_value[self: inout Encoder, v: f64] {
        mut w = writer::text_writer[addr[self.out]];
        match json::write_float[w, v] { Ok[n] => {}, Err[x] => { set self.full = true; }, };
    }

    op bool_value[self: inout Encoder, v: bool] {
        if[v] {
            self.raw["true"];
        } else {
            self.raw["false"];
        };
    }

    op open[self: inout Encoder] {
        self.raw["{"];
        set self.comma = false;
    }

    op close[self: inout Encoder] {
        self.raw["}"];
        set self.comma = true;
    }

    op open_array[self: inout Encoder] {
        self.raw["["];
        set self.comma = false;
    }

    op close_array[self: inout Encoder] {
        self.raw["]"];
        set self.comma = true;
    }

    op item[self: inout Encoder] {
        if[self.comma] {
            self.raw[","];
        };
        set self.comma = true;
    }

    op key[self: inout Encoder, name: str] {
        self.item[];
        self.str_value[name];
        self.raw[":"];
    }

    // ---- schema

    op begin_properties[self: inout Encoder] {
        set self.comma = false;
    }

    op begin_required[self: inout Encoder] {
        set self.comma = false;
    }

    op required[self: inout Encoder, name: str] {
        self.item[];
        self.str_value[name];
    }

    op scalar[self: inout Encoder, name: str] {
        self.start_schema[];
        self.raw["\"type\":\""];
        self.raw[name];
        self.raw["\"}"];
    }

    op integer[self: inout Encoder, signed: bool] {
        self.start_schema[];
        self.raw["\"type\":\"integer\""];
        if[!signed] {
            self.raw[",\"minimum\":0"];
        };
        self.raw["}"];
    }

    // a property's key; the schema written next carries its description
    op property[self: inout Encoder, name: str] {
        self.key[name];
        expr all          = self.notes.as_str[];
        mut at: i64       = 0;
        set self.note_at  = 0;
        set self.note_end = 0;
        limit[at < (all.len as i64)] {
            mut x = at;
            limit[x < (all.len as i64) && all[x] != 0][x += 1] {};
            mut y = x + 1;
            limit[y < (all.len as i64) && all[y] != 0][y += 1] {};
            if[strings::equal[all[(at as u64) until (x as u64)], name]] {
                set self.note_at  = x + 1;
                set self.note_end = y;
            };
            set at = y + 1;
        };
    }

    // the "{" of a schema, with the pending description
    op start_schema[self: inout Encoder] {
        self.raw["{"];
        if[self.note_end > self.note_at] {
            self.raw["\"description\":"];
            mut w    = writer::text_writer[addr[self.out]];
            expr all = self.notes.as_str[];
            match json::write_string[w, all[(self.note_at as u64) until (self.note_end as u64)]] {
                Ok[n] => {},
                Err[x] => { set self.full = true; },
            };
            self.raw[","];
            set self.note_end = 0;
        };
    }

    // an array schema up to its items (count < 0: any length)
    op array_of[self: inout Encoder, count: i64] {
        self.start_schema[];
        self.raw["\"type\":\"array\","];
        if[count >= 0] {
            self.raw["\"minItems\":"];
            self.int_value[count];
            self.raw[",\"maxItems\":"];
            self.int_value[count];
            self.raw[","];
        };
        self.raw["\"items\":"];
    }

    op deinit[self: inout Encoder] {
        self.out.release[];
        self.notes.release[];
    }
}

func encoder_new[] return[Encoder] {
    return Encoder[
        out = text::builder_new[heap::default_allocator[]],
        comma = false,
        notes = text::builder_new[heap::default_allocator[]],
        note_at = 0,
        note_end = 0,
        full = false,
        at = 0,
    ];
}

// ---- decoding --------------------------------------------------------------------------------------------

const E_NONE: i64    = 0;
const E_SYNTAX: i64  = 1; // not JSON
const E_MISSING: i64 = 2; // a required field is absent
const E_TYPE: i64    = 3; // a value of the wrong type
const E_RANGE: i64   = 4; // a number that does not fit its field
const E_LENGTH: i64  = 5; // an array of the wrong length
const E_MEMORY: i64  = 6;

store Decoder {
    mut doc:    document::document;
    mut mem:    arena::arena;
    mut root:   i64;
    mut code:   i64;           // E_*, the first failure
    mut name:   array[u8, 64]; // the field it happened at
    mut named:  i64;
    mut node:   i64;           // the value the take ops read
    mut mem_at: i64;           // the room for the slice being read

    // parse src; false (code E_SYNTAX) when it is not JSON
    op parse[self: inout Decoder, src: str] return[bool] {
        self.doc.clear[];
        @unsafe {
            self.mem.reset_force[];
        };
        set self.code  = E_NONE;
        set self.named = 0;
        match json::parse[self.doc, src] {
            Ok[r] => {
                set self.root = r;
                return true;
            },
            Err[x] => {
                set self.root = document::NONE;
                set self.code = E_SYNTAX;
                return false;
            },
        };
    }

    op ok[self: inout Decoder] return[bool] {
        return self.code == E_NONE;
    }

    // the field the first failure was at, "" when none was
    op where[self: inout Decoder] return[str from self] {
        return self.name[0 until self.named] as str;
    }

    op reason[self: inout Decoder] return[str] {
        match self.code {
            0 => { return "no error"; },
            1 => { return "invalid JSON"; },
            2 => { return "missing field"; },
            3 => { return "wrong type"; },
            4 => { return "number out of range"; },
            5 => { return "wrong number of items"; },
            _ => { return "out of memory"; },
        };
    }

    op fail[self: inout Decoder, code: i64] {
        if[self.code == E_NONE] {
            set self.code = code;
        };
    }

    private op at[self: inout Decoder, name: str] {
        if[self.code != E_NONE] {
            return;
        };
        mut k: i64 = 0;
        limit[k < (name.len as i64) && k < 64][k += 1] {
            set self.name[k] = name[k];
        };
        set self.named = k;
    }

    // make node c the one the take ops read
    op seek[self: inout Decoder, c: i64] {
        set self.node = c;
    }

    op object[self: inout Decoder, n: i64] return[bool] {
        if[self.code == E_NONE && (n == document::NONE || self.doc.kind[n] != document::TABLE)] {
            set self.code = E_TYPE;
        };
        return self.code == E_NONE;
    }

    // whether object n has a value, not null, under name
    op has[self: inout Decoder, n: i64, name: str] return[bool] {
        if[self.code != E_NONE] {
            return false;
        };
        self.at[name];
        expr c = self.doc.get[n, name];
        return c != document::NONE && !self.doc.is_null[c];
    }

    // the value object n has under name
    op field[self: inout Decoder, n: i64, name: str] return[i64] {
        self.at[name];
        expr c = self.doc.get[n, name];
        if[c == document::NONE] {
            self.fail[E_MISSING];
        };
        return c;
    }

    op take_str[self: inout Decoder] return[str] {
        expr c = self.node;
        if[self.code != E_NONE] {
            return "";
        };
        if[self.doc.kind[c] != document::STRING] {
            self.fail[E_TYPE];
            return "";
        };
        expr s = self.doc.text_of[c];
        @unsafe {
            return view[bitcast[s.data, ptr[u8]], s.len as i64] as str;
        };
    }

    op take_bool[self: inout Decoder] return[bool] {
        expr c = self.node;
        if[self.code != E_NONE] {
            return false;
        };
        if[self.doc.kind[c] != document::BOOL] {
            self.fail[E_TYPE];
            return false;
        };
        return self.doc.as_bool[c];
    }

    // an integer that fits `bits` bits, signed or not
    op take_int[self: inout Decoder, bits: i64, signed: bool] return[i64] {
        expr c = self.node;
        if[self.code != E_NONE] {
            return 0;
        };
        if[self.doc.kind[c] != document::INT] {
            self.fail[E_TYPE];
            return 0;
        };
        expr v   = self.doc.as_int[c];
        mut fits = true;
        if[!signed && v < 0] {
            set fits = false;
        } elif[bits < 64 && signed] {
            expr half = 1 << (bits - 1);
            set fits  = v >= 0 - half && v < half;
        } elif[bits < 63] {
            set fits = v < (1 << bits);
        };
        if[!fits] {
            self.fail[E_RANGE];
            return 0;
        };
        return v;
    }

    op take_float[self: inout Decoder] return[f64] {
        expr c = self.node;
        if[self.code != E_NONE] {
            return 0.0;
        };
        expr k = self.doc.kind[c];
        if[k == document::INT] {
            return self.doc.as_int[c] as f64;
        };
        if[k != document::FLOAT] {
            self.fail[E_TYPE];
            return 0.0;
        };
        return self.doc.as_float[c];
    }

    // how many items the array node a has; `want` >= 0 requires that many
    op items[self: inout Decoder, a: i64, want: i64] return[i64] {
        if[self.code != E_NONE] {
            return 0;
        };
        if[self.doc.kind[a] != document::ARRAY] {
            self.fail[E_TYPE];
            return 0;
        };
        expr n = self.doc.len[a];
        if[want >= 0 && n != want] {
            self.fail[E_LENGTH];
            return 0;
        };
        return n;
    }

    // the item count of array a, with room for items of `size` bytes at
    // mem_at; 0 when it failed
    op slice_room[self: inout Decoder, a: i64, size: i64] return[i64] {
        expr n          = self.items[a, 0 - 1];
        set self.mem_at = self.room[n * size];
        if[self.code != E_NONE] {
            return 0;
        };
        return n;
    }

    op item[self: inout Decoder, a: i64, i: i64] return[i64] {
        return self.doc.at[a, i];
    }

    // n bytes that live until the next parse; 0 and E_MEMORY when out
    op room[self: inout Decoder, n: i64] return[i64] {
        if[self.code != E_NONE] {
            return 0;
        };
        @unsafe {
            expr a = arena::arena_allocator[bitcast[addr[self.mem], i64]];
            match a.alloc_addr[max_one[n], 16] {
                Ok[p] => {
                    return p;
                },
                Err[x] => {
                    set self.code = E_MEMORY;
                    return 0;
                },
            };
        };
    }

    op deinit[self: inout Decoder] {
        self.doc.deinit[];
        @unsafe {
            self.mem.deinit_force[];
        };
    }
}

private func max_one[n: i64] return[i64] {
    if[n < 1] {
        return 1;
    };
    return n;
}

func decoder_new[] return[Decoder] {
    mut name: array[u8, 64];
    over[i = 0 until 64] {
        set name[i] = 0;
    };
    return Decoder[
        doc = document::document_new[heap::default_allocator[]],
        mem = arena::arena_new[heap::default_allocator[]],
        root = document::NONE,
        code = E_NONE,
        name = name,
        named = 0,
        node = document::NONE,
        mem_at = 0,
    ];
}
