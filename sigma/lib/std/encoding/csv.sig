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

use[std::encoding::document];

const NONE: i64 = 0 - 1;

// one field at the cursor, onto the end of row; true when the row continues
private func field[
    d: document::document,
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
func parse[d: document::document, src: str, sep: u8] return[i64!document::FormatError] {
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
func parse_records[d: document::document, src: str, sep: u8] return[i64!document::FormatError] {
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
