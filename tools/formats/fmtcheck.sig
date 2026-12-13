/*
 * tools/formats/fmtcheck — parse one file with a libsig encoding parser.
 *
 *   fmtcheck FORMAT FILE [--json | --tagged | --emit]
 *
 * FORMAT is json, toml, yaml, xml, ini or csv; FILE "-" is standard input.
 * Exit 0 when the input parses, 1 when it is rejected (the reason and
 * line:column go to stdout), 2 on usage or I/O errors. --json prints the
 * parsed tree as compact JSON; --tagged prints it in toml-test's tagged
 * JSON ({"type": "integer", "value": "1"}), which makes this binary a
 * toml-test decoder. --emit writes the tree back in FORMAT (exit 3 when
 * the writer refuses it). Drives the conformance runners in tools/formats/.
 */
use[std::io];
use[std::io::writer];
use[std::platform::linux::consts];
use[std::fs::file];
use[std::process::args];
use[std::alloc::page];
use[std::core::strings];
use[std::core::errors];
use[std::encoding::document];
use[std::encoding::json];
use[std::encoding::toml];
use[std::encoding::yaml];
use[std::encoding::xml];
use[std::encoding::ini];
use[std::encoding::csv];

func tagged[d: document::document, n: i64, w: writer::writer] return[i64!errors::CoreError] {
    expr k = d.kind[n];
    if[k == document::TABLE] {
        w.write_byte[123]?;
        mut ch   = d.first[n];
        mut more = false;
        limit[ch != document::NONE] {
            if[more] {
                w.write_byte[44]?;
            };
            json::write_string[w, d.key_of[ch]]?;
            w.write_byte[58]?;
            tagged[d, ch, w]?;
            set more = true;
            set ch   = d.next[ch];
        };
        return w.write_byte[125];
    };
    if[k == document::ARRAY] {
        w.write_byte[91]?;
        mut ch   = d.first[n];
        mut more = false;
        limit[ch != document::NONE] {
            if[more] {
                w.write_byte[44]?;
            };
            tagged[d, ch, w]?;
            set more = true;
            set ch   = d.next[ch];
        };
        return w.write_byte[93];
    };
    w.write_str["{\"type\":\""]?;
    if[k == document::STRING] {
        w.write_str["string\",\"value\":"]?;
        json::write_string[w, d.text_of[n]]?;
    } else if[k == document::INT] {
        w.write_str["integer\",\"value\":\""]?;
        json::write_int[w, d.as_int[n]]?;
        w.write_byte[34]?;
    } else if[k == document::FLOAT] {
        w.write_str["float\",\"value\":\""]?;
        json::write_float[w, d.as_float[n]]?;
        w.write_byte[34]?;
    } else if[k == document::BOOL] {
        w.write_str["bool\",\"value\":\""]?;
        if[d.as_bool[n]] {
            w.write_str["true\""]?;
        } else {
            w.write_str["false\""]?;
        };
    } else if[k == document::DATETIME] {
        // toml-test names the four kinds by shape
        expr t        = d.text_of[n];
        mut kind = "datetime-local";
        if[t.len >= 3 && t[2] == 58] {
            set kind = "time-local";
        } else if[t.len == 10] {
            set kind = "date-local";
        } else {
            expr last = t[t.len - 1];
            if[last == 90 || last == 122 || (t.len > 19 && (t[t.len - 6] == 43 || t[t.len - 6] == 45))] {
                set kind = "datetime";
            };
        };
        w.write_str[kind]?;
        w.write_str["\",\"value\":"]?;
        json::write_string[w, t]?;
    } else {
        w.write_str["null\",\"value\":\"\""]?;
    };
    return w.write_byte[125];
}

func main[] return[i64] {
    expr argc = args::count[];
    if[argc != 3 && argc != 4] {
        io::print["usage: fmtcheck json|toml|yaml|xml|ini|csv FILE [--json|--tagged]\n"];
        return 2;
    };
    expr kind        = args::get[1];
    expr path        = args::get[2];
    mut outmode = "";
    if[argc == 4] {
        set outmode = args::get[3];
    };
    mut fd: i64 = 0;
    if[!strings::equal[path, "-"]] {
        match file::open[path, consts::O_RDONLY] {
            Ok[f] => { set fd = f; },
            Err[e] => { io::print["cannot open file\n"]; return 2; },
        };
    };
    expr a = page::page_allocator[];
    match file::read_all[fd] {
        Ok[text] => {
            mut d         = document::document_new[a];
            mut root: i64 = 0 - 1;
            if[strings::equal[kind, "json"]] {
                match json::parse[d, text] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else if[strings::equal[kind, "toml"]] {
                match toml::parse[d, text, a] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else if[strings::equal[kind, "yaml"]] {
                match yaml::parse[d, text, a] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else if[strings::equal[kind, "xml"]] {
                match xml::parse[d, text, a] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else if[strings::equal[kind, "ini"]] {
                match ini::parse[d, text] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else if[strings::equal[kind, "csv"]] {
                match csv::parse[d, text, 44] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else if[strings::equal[kind, "csv-records"]] {
                match csv::parse_records[d, text, 44] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else if[strings::equal[kind, "yaml-stream"]] {
                match yaml::parse_stream[d, text, a] { Ok[r] => { set root = r; }, Err[e] => {}, };
            } else {
                io::print["unknown format\n"];
                return 2;
            };
            if[root < 0] {
                io::print[
                    document::describe[d.err_code],
                    " at ",
                    document::line_of[text, d.err_offset],
                    ":",
                    document::column_of[text, d.err_offset],
                    "\n",
                ];
                return 1;
            };
            expr w = writer::stdout[];
            if[strings::equal[outmode, "--json"]] {
                json::write[d, root, w];
                w.write_byte[10];
            } else if[strings::equal[outmode, "--emit"]] {
                // the same format back, from the parsed tree
                mut wr: i64 = 0;
                if[strings::equal[kind, "json"]] {
                    match json::write[d, root, w] { Ok[x] => {}, Err[e] => { set wr = 1; }, };
                } else if[strings::equal[kind, "toml"]] {
                    match toml::write[d, root, w] { Ok[x] => {}, Err[e] => { set wr = 1; }, };
                } else if[strings::equal[kind, "yaml"]] {
                    match yaml::write[d, root, w] { Ok[x] => {}, Err[e] => { set wr = 1; }, };
                } else if[strings::equal[kind, "yaml-stream"]] {
                    match yaml::write_stream[d, root, w] { Ok[x] => {}, Err[e] => { set wr = 1; }, };
                } else if[strings::equal[kind, "xml"]] {
                    match xml::write[d, root, w] { Ok[x] => {}, Err[e] => { set wr = 1; }, };
                } else {
                    set wr = 1;
                };
                if[wr != 0] {
                    return 3;
                };
            } else if[strings::equal[outmode, "--tagged"]] {
                tagged[d, root, w];
                w.write_byte[10];
            };
            return 0;
        },
        Err[e] => { io::print["cannot read file\n"]; return 2; },
    };
    return 2;
}
