/*
 * std/encoding/csv — comma-separated values (RFC 4180) into a document tree.
 *
 *   mut d = document::document_new[a];
 *   match csv::parse[d, text, 44] {          // 44 = ','; 9 = tab for TSV
 *       Ok[rows] => { d.text_of[d.at[d.at[rows, 0], 2]] ... },
 *       Err[e] => { ... d.err_offset },
 *   };
 *   csv::parse_records[d, text, 44]          first row as field names
 *
 * A file too large for a tree is read a record at a time, in the memory of
 * its longest record, from text or from any std::io::reader:
 *
 *   mut r = csv::records[a, text, 44];       // or records_from[a, source, 44]
 *   defer r.deinit[];
 *   limit[r.next[]?] { r.field[2] ... r.count[] ... };
 *
 * parse gives an ARRAY of rows, each an ARRAY of STRING fields (rows may
 * differ in length). parse_records uses the first row as the header and
 * gives an ARRAY of TABLEs keyed by it; every row must then have as many
 * fields as the header. Fields may be quoted ("a, b"), with "" for a
 * quote and line breaks allowed inside. A quote inside an unquoted field
 * is kept as text (37°36'37.8"N); text after a closing quote is an error. Rows end at LF or CRLF; a
 * final line break does not start an empty row. Checked with
 * csv-spectrum (build/external/formats/csv-spectrum).
 */

mode[functional];

use[std::alloc::allocator];
use[std::core::bytes];
use[std::core::integers];
use[std::core::memory];
use[std::core::strings];
use[std::encoding::document];
use[std::io::reader];

const NONE: i64 = 0 - 1;

// one field at the cursor, onto the end of row; true when the row continues
private func field[
    d: inout document::document,
    src: str,
    c: document::cursor,
    sep: u8,
    row: i64,
] return[bool!document::FormatError] {
    expr n     = src.len as i64;
    expr start = d.mark[];
    if[c.pos < n && src[c.pos] == 34] {
        expr open_at = c.pos;
        set c.pos += 1;
        limit {
            if[c.pos >= n] {
                d.fail[document::E_UNCLOSED, open_at]?;
            };
            expr ch = src[c.pos];
            if[ch == 34] {
                if[c.pos + 1 < n && src[c.pos + 1] == 34] {
                    d.push_byte[34]?;
                    set c.pos += 2;
                    continue;
                };
                set c.pos += 1;
                break;
            };
            d.push_byte[ch]?;
            set c.pos += 1;
        };
        if[c.pos < n && src[c.pos] != sep && src[c.pos] != 10 && !(src[c.pos] == 13 && c.pos + 1 < n && src[c.pos + 1] == 10)] {
            d.fail[document::E_CHAR, c.pos]?;
        };
    } else {
        limit[c.pos < n && src[c.pos] != sep && src[c.pos] != 10][c.pos += 1] {
            expr ch = src[c.pos];
            if[ch == 13 && c.pos + 1 < n && src[c.pos + 1] == 10] {
                break;
            };
            d.push_byte[ch]?;
        };
    };
    expr f = d.add_text[document::STRING, start]?;
    d.append[row, f];
    if[c.pos < n && src[c.pos] == sep] {
        set c.pos += 1;
        return Ok[true];
    };
    // the end of the row
    if[c.pos < n && src[c.pos] == 13] {
        set c.pos += 1;
    };
    if[c.pos < n && src[c.pos] == 10] {
        set c.pos += 1;
    };
    return Ok[false];
}

// Rows of fields separated by sep (',' = 44); an ARRAY of ARRAYs of STRING.
func parse[d: inout document::document, src: str, sep: u8] return[i64!document::FormatError] {
    expr n = src.len as i64;
    mut c  = document::cursor_new[];
    if[n >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF] {
        set c.pos = 3;
    };
    expr rows = d.add_array[]?;
    limit[c.pos < n] {
        expr row = d.add_array[]?;
        // flags: where the row starts, for errors about it
        d.set_flags[row, c.pos];
        d.append[rows, row];
        limit[field[d, src, c, sep, row]?] {};
    };
    return Ok[rows];
}

// The first row names the fields; an ARRAY of TABLEs, one per later row.
func parse_records[d: inout document::document, src: str, sep: u8] return[i64!document::FormatError] {
    expr rows   = parse[d, src, sep]?;
    expr out    = d.add_array[]?;
    expr header = d.first[rows];
    if[header == NONE] {
        return Ok[out];
    };
    expr width = d.len[header];
    mut r      = d.next[header];
    limit[r != NONE] {
        if[d.len[r] != width] {
            return d.fail[document::E_CHAR, d.flags[r]];
        };
        expr rec = d.add_table[]?;
        mut h    = d.first[header];
        mut f    = d.first[r];
        limit[f != NONE] {
            expr x  = d.nodes.get[h];
            expr cf = d.add[document::STRING, d.nodes.get[f].a, d.nodes.get[f].b]?;
            d.append_keyed[rec, x.a, x.b, cf];
            set h = d.next[h];
            set f = d.next[f];
        };
        d.append[out, rec];
        set r = d.next[r];
    };
    return Ok[out];
}

// ---- a record at a time ------------------------------------------------------------------------

errset ReadError {
    Syntax; // err_code and err_offset say what and where
    OutOfMemory;
    Io;     // the reader failed
}

// where in a field the scan is
const AT_START: i64  = 0;
const IN_TEXT: i64   = 1; // no quotes around it
const IN_QUOTES: i64 = 2;
const AT_QUOTE: i64  = 3; // after a quote in quotes: the closing one, or the first of ""
const ENDED: i64     = 4; // the record did

const WINDOW: i64      = 65536;   // the first window over a reader
const FIELDS: i64      = 32;      // the first table of fields
const FIELD_BYTES: i64 = 16;      // of the table: where a field is, and its length
const UNQUOTED: i64    = 1 << 62; // in the first: the field is in text of its own, "" made "

const LF: u8    = 10;
const CR: u8    = 13;
const QUOTE: u8 = 34;

/*
 * The records of a text or a reader, one at a time. field, count, find and
 * offset are about the record next[] came to; what field gives is a view that
 * the following next[] or deinit[] ends, and using it after one is S018. Rows
 * and fields are those of parse.
 *
 * The input is seen through a window: the whole text, or what was read of the
 * reader and is still needed. Places in it count from the start of the record,
 * so that the window can move while a record is read.
 */
store record_reader {
    mut text:       str; // the input, when it is a text
    source:         reader::reader;
    alloc:          allocator::allocator;
    sep:            u8;
    mut more:       bool; // the reader may have more
    mut window:     i64;
    mut window_cap: i64;  // 0: the window is the text
    mut end:        i64;  // the bytes in the window
    mut base:       i64;  // where in the input the window starts
    mut start:      i64;  // where in the window the record does
    mut fields:     i64;
    mut fields_cap: i64;
    mut n_fields:   i64;
    mut undone:     i64; // the text of UNQUOTED fields
    mut undone_cap: i64;
    mut undone_len: i64;
    // the scan, when it waits for more input
    mut pos:        i64;
    mut state:      i64;
    mut from_:      i64; // the field's first byte, or that of what is not yet in undone
    mut opened:     i64; // its first quote
    mut undone_at:  i64; // where in undone the field starts, NONE when it is not there
    mut err_code:   i64; // document's E_*, for describe
    mut err_offset: i64;

    /*
     * On to the next record; false at the end of the input. After an error
     * there is no way on: every later call gives it again.
     */
    op next[self: inout ptr[record_reader]] return[bool!ReadError] {
        if[self.err_code != document::E_NONE] {
            return self.failed[];
        };
        if[self.base == 0 && self.start == 0 && self.pos == 0] {
            self.skip_mark[]?;
        };
        set self.start += self.pos;
        set self.pos        = 0;
        set self.n_fields   = 0;
        set self.undone_len = 0;
        set self.undone_at  = NONE;
        set self.state      = AT_START;
        if[self.start == self.end && !self.refill[]?] {
            return Ok[false];
        };
        limit[!self.scan[]?] {
            self.refill[]?;
        };
        return Ok[true];
    }

    // the fields of the record
    op count[self: noescape ptr[record_reader]] return[i64] {
        return self.n_fields;
    }

    // field i of the record, counted from 0
    op field[self: noescape ptr[record_reader], i: i64] return[str] {
        if[i < 0 || i >= self.n_fields] {
            panic["csv: the record has no such field"];
        };
        @unsafe {
            expr entry = self.fields +% i *% FIELD_BYTES;
            expr at_   = deref[bitcast[entry, rawptr], i64];
            expr len   = deref[bitcast[entry +% 8, rawptr], i64];
            if[len == 0] {
                return "";
            };
            mut p = self.window +% self.start +% at_;
            if[at_ >= UNQUOTED] {
                set p = self.undone +% (at_ -% UNQUOTED);
            };
            return view[bitcast[p, ptr[u8]], len] as str;
        };
    }

    // which field of the record is name, or -1: for the row that names them
    op find[self: noescape ptr[record_reader], name: str] return[i64] {
        over[i = 0 until self.n_fields] {
            if[strings::equal[self.field[i], name]] {
                return i;
            };
        };
        return NONE;
    }

    // where in the input the record starts
    op offset[self: noescape ptr[record_reader]] return[i64] {
        return self.base + self.start;
    }

    op deinit[self: inout ptr[record_reader]] {
        @unsafe {
            if[self.window_cap > 0] { self.alloc.free_addr[self.window, self.window_cap, 16]; };
            if[self.fields_cap > 0] { self.alloc.free_addr[self.fields, self.fields_cap, 16]; };
            if[self.undone_cap > 0] { self.alloc.free_addr[self.undone, self.undone_cap, 16]; };
        };
        set self.window_cap = 0;
        set self.fields_cap = 0;
        set self.undone_cap = 0;
        set self.n_fields   = 0;
        set self.start      = 0;
        set self.pos        = 0;
        set self.end        = 0;
        set self.more       = false;
    }

    private op failed[self: inout ptr[record_reader]] return[bool!ReadError] {
        if[self.err_code == document::E_MEMORY] { return Err[ReadError.OutOfMemory]; };
        if[self.err_code == document::E_READ] { return Err[ReadError.Io]; };
        return Err[ReadError.Syntax];
    }

    // code about byte i of the record
    private op fail[self: inout ptr[record_reader], code: i64, i: i64] return[bool!ReadError] {
        set self.err_code   = code;
        set self.err_offset = self.base + self.start + i;
        return self.failed[];
    }

    // over a UTF-8 byte order mark
    private op skip_mark[self: inout ptr[record_reader]] return[bool!ReadError] {
        @unsafe {
            mut k: i64 = 0;
            limit[k < 3] {
                if[k == self.end && !self.refill[]?] {
                    return Ok[false];
                };
                if[memory::load_u8[self.window +% k] as i64 != [0xEF, 0xBB, 0xBF][k]] {
                    return Ok[false];
                };
                set k += 1;
            };
            set self.start = 3;
        };
        return Ok[true];
    }

    // read on, the record moved to the front of the window; false at the end
    private op refill[self: inout ptr[record_reader]] return[bool!ReadError] {
        if[!self.more] {
            return Ok[false];
        };
        @unsafe {
            if[self.start > 0] {
                bytes::move[self.window, self.window +% self.start, self.end - self.start];
                set self.base += self.start;
                set self.end -= self.start;
                set self.start = 0;
            };
            if[self.end == self.window_cap] {
                set self.window     = self.grown[self.window, self.window_cap, self.window_cap + 1, WINDOW]?;
                set self.window_cap = grown_cap[self.window_cap, self.window_cap + 1, WINDOW];
            };
            match self.source.read_some[self.window + self.end, self.window_cap - self.end] {
                Ok[n] => {
                    set self.end += n;
                    set self.more = n > 0;
                },
                Err[e] => { return self.fail[document::E_READ, self.end]; },
            };
        };
        return Ok[self.more];
    }

    // the block at blk of cap bytes with room for need
    private @unsafe op grown[
        self: inout ptr[record_reader],
        blk: i64,
        cap: i64,
        need: i64,
        least: i64,
    ] return[i64!ReadError] {
        expr new_cap = grown_cap[cap, need, least];
        if[cap == 0] {
            match self.alloc.alloc_addr[new_cap, 16] {
                Ok[p] => { return Ok[p]; },
                Err[e] => {},
            };
        } else {
            match self.alloc.realloc_addr[blk, cap, 16, new_cap] {
                Ok[p] => { return Ok[p]; },
                Err[e] => {},
            };
        };
        self.fail[document::E_MEMORY, 0]?;
        return Err[ReadError.OutOfMemory];
    }

    // room for n more in the table
    private @unsafe op more_fields[self: inout ptr[record_reader], n: i64] return[bool!ReadError] {
        expr need = (self.n_fields +% n) *% FIELD_BYTES;
        if[need > self.fields_cap] {
            expr cap            = self.fields_cap;
            set self.fields     = self.grown[self.fields, cap, need, FIELDS * FIELD_BYTES]?;
            set self.fields_cap = grown_cap[cap, need, FIELDS * FIELD_BYTES];
        };
        return Ok[true];
    }

    // the record's next field: len bytes at at_
    private @unsafe op add_field[self: inout ptr[record_reader], at_: i64, len: i64] return[bool!ReadError] {
        self.more_fields[1]?;
        expr used = self.n_fields *% FIELD_BYTES;
        memory::store_i64[self.fields +% used, at_];
        memory::store_i64[self.fields +% used +% 8, len];
        set self.n_fields += 1;
        return Ok[true];
    }

    // bytes [from_, to_) of the record, onto the end of undone
    private @unsafe op undo[self: inout ptr[record_reader], from_: i64, to_: i64] return[bool!ReadError] {
        expr len  = to_ - from_;
        expr need = self.undone_len + len;
        if[need > self.undone_cap] {
            expr cap            = self.undone_cap;
            set self.undone     = self.grown[self.undone, cap, need, 256]?;
            set self.undone_cap = grown_cap[cap, need, 256];
        };
        bytes::copy[self.undone +% self.undone_len, self.window +% self.start +% from_, len];
        set self.undone_len = need;
        return Ok[true];
    }

    // the field in quotes whose bytes from from_ to to_ are not in undone yet
    private @unsafe op add_quoted[self: inout ptr[record_reader], from_: i64, to_: i64] return[bool!ReadError] {
        if[self.undone_at == NONE] {
            return self.add_field[from_, to_ - from_];
        };
        self.undo[from_, to_]?;
        expr at_           = self.undone_at;
        set self.undone_at = NONE;
        return self.add_field[UNQUOTED + at_, self.undone_len - at_];
    }

    /*
     * scan for plain fields eight bytes at a time, and in them from field to
     * field: from pos, in the field that starts at from_, and on until the record
     * ends (ENDED), a field in quotes comes (AT_START) or fewer are left (IN_TEXT).
     * Loads and stores are written out: calls here cost more than the work.
     */
    private @unsafe op scan_words[self: inout ptr[record_reader], p: i64, n: i64] return[i64!ReadError] {
        expr each_s = bytes::in_each[self.sep];
        expr each_n = bytes::in_each[LF];
        mut i       = self.pos;
        mut first   = self.from_;
        mut out     = self.fields +% self.n_fields *% FIELD_BYTES;
        mut state   = IN_TEXT;
        limit[state == IN_TEXT && i +% 8 <= n] {
            mut hits = bytes::each_hit[deref[bitcast[p +% i, rawptr], u64], each_s, each_n];
            // eight fields may end here
            if[hits != 0 && out +% 8 *% FIELD_BYTES > self.fields +% self.fields_cap] {
                set self.n_fields = (out -% self.fields) / FIELD_BYTES;
                self.more_fields[8]?;
                set out = self.fields +% self.n_fields *% FIELD_BYTES;
            };
            limit[hits != 0] {
                expr at_    = i +% (integers::ctz[hits] >> 3);
                mut end_    = at_;
                expr is_end = deref[bitcast[p +% at_, rawptr], u8] == LF;
                if[is_end && at_ > first && deref[bitcast[p +% at_ -% 1, rawptr], u8] == CR] {
                    set end_ = at_ -% 1;
                };
                set deref[bitcast[out, rawptr], i64]      = first;
                set deref[bitcast[out +% 8, rawptr], i64] = end_ -% first;
                set out                                   = out +% FIELD_BYTES;
                set first                                 = at_ +% 1;
                set hits                                  = hits & (hits -% 1);
                if[is_end] {
                    set state = ENDED;
                    break;
                };
                if[first >= n || deref[bitcast[p +% first, rawptr], u8] == QUOTE] {
                    set state = AT_START;
                    break;
                };
            };
            set i = i +% 8;
        };
        set self.n_fields = (out -% self.fields) / FIELD_BYTES;
        set self.from_    = first;
        set self.pos      = i;
        if[state != IN_TEXT] { set self.pos = first; };
        return Ok[state];
    }

    // read the record on from pos; false when the window ended before it did
    private op scan[self: inout ptr[record_reader]] return[bool!ReadError] {
        @unsafe {
            expr p    = self.window +% self.start;
            expr n    = self.end - self.start;
            expr sep  = self.sep;
            mut i     = self.pos;
            mut state = self.state;
            mut first = self.from_;
            limit {
                if[state == AT_START] {
                    if[i >= n] {
                        if[self.more] { break; };
                        self.add_field[i, 0]?;
                        return self.record_ends[i];
                    };
                    set state = IN_TEXT;
                    if[memory::load_u8[p +% i] == QUOTE] {
                        set self.opened = i;
                        set i           = i +% 1;
                        set state       = IN_QUOTES;
                    };
                    set first = i;
                };
                if[state == IN_TEXT] {
                    if[bytes::UNALIGNED] {
                        set self.pos   = i;
                        set self.from_ = first;
                        set state      = self.scan_words[p, n]?;
                        set i          = self.pos;
                        set first      = self.from_;
                        if[state == ENDED] { return Ok[true]; };
                    };
                    limit[state == IN_TEXT && i < n][i = i +% 1] {
                        expr c = memory::load_u8[p +% i];
                        if[c == LF] {
                            self.add_field[first, line_end[p, first, i] -% first]?;
                            return self.record_ends[i +% 1];
                        };
                        if[c == sep] {
                            self.add_field[first, i -% first]?;
                            set first = i +% 1;
                            set state = AT_START;
                        };
                    };
                    if[state == AT_START] {
                        set i = first;
                        continue;
                    };
                    if[self.more] { break; };
                    self.add_field[first, n -% first]?;
                    return self.record_ends[n];
                };
                if[state == IN_QUOTES] {
                    expr k = bytes::find[p +% i, n -% i, QUOTE];
                    if[k < 0] {
                        if[!self.more] { return self.fail[document::E_UNCLOSED, self.opened]; };
                        set i = n;
                        break;
                    };
                    set i     = i +% k +% 1;
                    set state = AT_QUOTE;
                };
                // after a quote, at byte i
                if[i >= n] {
                    if[self.more] { break; };
                    self.add_quoted[first, i -% 1]?;
                    return self.record_ends[i];
                };
                expr c = memory::load_u8[p +% i];
                if[c == QUOTE] {
                    if[self.undone_at == NONE] { set self.undone_at = self.undone_len; };
                    self.undo[first, i]?;
                    set i     = i +% 1;
                    set first = i;
                    set state = IN_QUOTES;
                } elif[c == sep] {
                    self.add_quoted[first, i -% 1]?;
                    set i     = i +% 1;
                    set state = AT_START;
                } elif[c == LF] {
                    self.add_quoted[first, i -% 1]?;
                    return self.record_ends[i +% 1];
                } else {
                    if[c == CR && i +% 1 >= n && self.more] { break; };
                    if[c != CR || i +% 1 >= n || memory::load_u8[p +% i +% 1] != LF] {
                        return self.fail[document::E_CHAR, i];
                    };
                    self.add_quoted[first, i -% 1]?;
                    return self.record_ends[i +% 2];
                };
            };
            set self.pos   = i;
            set self.state = state;
            set self.from_ = first;
        };
        return Ok[false];
    }

    // the next record starts at byte i of this one
    private op record_ends[self: inout ptr[record_reader], i: i64] return[bool!ReadError] {
        set self.pos = i;
        return Ok[true];
    }
}

// where the last field of a line ends whose LF is byte at_: before a CR
private @unsafe func line_end[p: i64, first: i64, at_: i64] return[i64] {
    if[at_ > first && memory::load_u8[p +% at_ -% 1] == CR] {
        return at_ -% 1;
    };
    return at_;
}

private func grown_cap[cap: i64, need: i64, least: i64] return[i64] {
    mut n = cap * 2;
    if[n < least] { set n = least; };
    if[n < need] { set n = need; };
    return n;
}

// The records of text, its fields separated by sep (',' = 44).
func records[a: allocator::allocator, text: str, sep: u8] return[record_reader] {
    @unsafe {
        mut r      = records_from[a, reader::reader_new[0, no_input], sep];
        set r.text = text;
        set r.more = false;
        set r.end  = text.len as i64;
        if[text.len > 0] { set r.window = bitcast[text.data, i64]; };
        return r;
    };
}

// The records of what source reads.
func records_from[a: allocator::allocator, source: reader::reader, sep: u8] return[record_reader] {
    return record_reader[
        text = "",
        source = source,
        alloc = a,
        sep = sep,
        more = true,
        window = 0,
        window_cap = 0,
        end = 0,
        base = 0,
        start = 0,
        fields = 0,
        fields_cap = 0,
        n_fields = 0,
        undone = 0,
        undone_cap = 0,
        undone_len = 0,
        pos = 0,
        state = AT_START,
        from_ = 0,
        opened = 0,
        undone_at = NONE,
        err_code = document::E_NONE,
        err_offset = 0,
    ];
}

private func no_input[impl: i64, buf: i64, len: i64] return[i64] {
    return 0;
}
