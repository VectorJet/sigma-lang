/*
 * examples/apps/json_parser.sig — a small flat-object JSON parser.
 *
 * Modern port of the pre-bootstrap parser. Supports objects whose values are
 * strings, signed integers, booleans or null. String escapes are preserved as
 * JSON text (the parser skips escaped quotes correctly). Nested values and
 * floating-point numbers are deliberately rejected.
 *
 * Run: printf '{"name":"Sigma","version":2,"safe":true}' | ./build/json_parser
 */

use[std::io];
use[std::core::strings];

errset JsonError {
    UnexpectedEnd;
    ExpectedString;
    UnterminatedString;
    ExpectedColon;
    ExpectedValue;
    InvalidNumber;
    ExpectedCommaOrEnd;
}

store parser {
    source:  str;
    mut pos: i64;

    op skip_ws[self: parser] {
        limit[self.pos < (self.source.len as i64) && strings::is_space[self.source[self.pos]]][self.pos += 1] {
        };
    }

    op parse_string[self: parser] return[str!JsonError] {
        if[self.pos >= (self.source.len as i64) || self.source[self.pos] != 34] {
            return Err[JsonError.ExpectedString];
        };
        set self.pos += 1;
        expr start = self.pos;
        limit[self.pos < (self.source.len as i64)] {
            if[self.source[self.pos] == 34] {
                expr result = self.source[start until (self.pos as u64)];
                set self.pos += 1;
                return Ok[result];
            };
            if[self.source[self.pos] == 92] {
                // A backslash escapes the next byte; the final JSON string
                // remains a view into the original input.
                set self.pos += 2;
            } else {
                set self.pos += 1;
            };
        };
        return Err[JsonError.UnterminatedString];
    }

    op parse_number[self: parser] return[i64!JsonError] {
        expr start = self.pos;
        if[self.pos < (self.source.len as i64) && self.source[self.pos] == 45] {
            set self.pos += 1;
        };
        mut digits: i64 = 0;
        limit[self.pos < (self.source.len as i64) && strings::is_digit[self.source[self.pos]]][self.pos += 1] {
            set digits += 1;
        };
        if[digits == 0] {
            return Err[JsonError.InvalidNumber];
        };
        match strings::parse_i64[self.source[start until (self.pos as u64)]] {
            Ok[n] => { return Ok[n]; },
            Err[e] => { return Err[JsonError.InvalidNumber]; },
        };
    }

    op consume[self: parser, literal: str] return[bool] {
        expr end = self.pos + (literal.len as i64);
        if[end > (self.source.len as i64)] {
            return false;
        };
        if[strings::equal[self.source[self.pos until (end as u64)], literal]] {
            set self.pos = end;
            return true;
        };
        return false;
    }
}

func parse_value[p: parser] return[bool] {
    p.skip_ws[];
    if[p.pos >= (p.source.len as i64)] {
        return false;
    };
    expr c = p.source[p.pos];
    if[c == 34] {
        match p.parse_string[] {
            Ok[value] => { io::print["\"", value, "\""]; return true; },
            Err[e] => { return false; },
        };
    };
    if[c == 116 && p.consume["true"]] {
        io::print["true"];
        return true;
    };
    if[c == 102 && p.consume["false"]] {
        io::print["false"];
        return true;
    };
    if[c == 110 && p.consume["null"]] {
        io::print["null"];
        return true;
    };
    match p.parse_number[] {
        Ok[n] => { io::print[n]; return true; },
        Err[e] => { return false; },
    };
}

func parse_object[source: str] return[bool] {
    mut p = parser[source = source, pos = 0];
    p.skip_ws[];
    guard[p.pos < (source.len as i64) && source[p.pos] == 123] else { return false; };
    set p.pos += 1;
    io::print["object {\n"];
    p.skip_ws[];
    if[p.pos < (source.len as i64) && source[p.pos] == 125] {
        set p.pos += 1;
        p.skip_ws[];
        io::print["}\n"];
        return p.pos == (source.len as i64);
    };

    limit {
        match p.parse_string[] {
            Ok[key] => {
                p.skip_ws[];
                guard[p.pos < (source.len as i64) && source[p.pos] == 58] else { return false; };
                set p.pos += 1;
                p.skip_ws[];
                io::print["  ", key, ": "];
                guard[parse_value[p]] else { return false; };
                io::print["\n"];
            },
            Err[e] => { return false; },
        };

        p.skip_ws[];
        guard[p.pos < (source.len as i64)] else { return false; };
        if[source[p.pos] == 125] {
            set p.pos += 1;
            break;
        };
        guard[source[p.pos] == 44] else { return false; };
        set p.pos += 1;
        p.skip_ws[];
    };

    p.skip_ws[];
    io::print["}\n"];
    return p.pos == (source.len as i64);
}

func main[] return[i64] {
    mut input: array[u8, 4096];
    expr n = io::readln[input[..]];
    if[n == 0] {
        io::eprint[["json_parser: expected one JSON object on stdin\n"]];
        return 2;
    };
    expr source = input[0 until (n as u64)] as str;
    if[parse_object[source]] {
        return 0;
    };
    io::eprint[["json_parser: malformed or unsupported JSON object\n"]];
    return 1;
}
