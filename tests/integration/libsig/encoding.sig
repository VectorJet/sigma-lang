// libsig encoding: JSON, TOML, YAML, XML, INI and CSV into one document
// tree; writers for JSON, TOML, YAML and XML; exact float text conversion.
// (Full conformance runs against the suites in build/external/formats: tools/tasks/formats.sigs.)
// expect-out: {"name":"sigma","tags":["a","b\n"],"pi":3.14159,"n":-7,"ok":true,"none":null}
// expect-out: ok
use[std::io];
use[std::io::writer];
use[std::alloc::page];
use[std::alloc::allocator];
use[std::core::strings];
use[std::core::floatconv];
use[std::encoding::document];
use[std::encoding::json];
use[std::encoding::toml];
use[std::encoding::yaml];
use[std::encoding::xml];
use[std::encoding::ini];
use[std::encoding::csv];

func check[c: bool, msg: str] {
    if[!c] {
        io::print[msg, "\n"];
        panic["check failed"];
    };
}

func text_is[d: document::document, n: i64, want: str] return[bool] {
    return strings::equal[d.text_of[n], want];
}

// the text a writer produced into buf
func written[buf: noescape slice[u8], n: i64] return[str] {
    return buf[0 until n] as str;
}

func writers[a: allocator::allocator] {
    @unsafe {
        mut d = document::document_new[a];
        mut e = document::document_new[a];
        mut buf: array[u8, 4096];
        mut sink = writer::sink_new[bitcast[addr[buf[0]], i64], 4096];
        expr sp = addr[sink];
        expr w = writer::sink_writer[bitcast[sp, i64]];
        mut root: i64 = 0 - 1;
        expr src = "{\"title\": \"a: b\", \"n\": 3, \"server\": {\"port\": 80, \"tls\": {\"on\": true}}, \"fruit\": [{\"name\": \"apple\"}, {\"name\": \"yes\"}], \"r\": 0.1, \"list\": [1, [2, 3]]}";
        match json::parse[d, src] { Ok[r] => { set root = r; }, Err[x] => { check[false, "writers: json in"]; }, };

        // TOML
        toml::write[d, root, w];
        check[strings::equal[written[buf[..], sp.used[]], "title = \"a: b\"\nn = 3\nr = 0.1\nlist = [1, [2, 3]]\n\n[server]\nport = 80\n\n[server.tls]\non = true\n\n[[fruit]]\nname = \"apple\"\n\n[[fruit]]\nname = \"yes\"\n"], "toml text"];
        mut t: i64 = 0 - 1;
        match toml::parse[e, written[buf[..], sp.used[]], a] { Ok[r] => { set t = r; }, Err[x] => { check[false, "toml reparse"]; }, };
        check[d.as_bool[d.path[root, "server.tls.on"]] && e.as_bool[e.path[t, "server.tls.on"]] && text_is[e, e.get[e.at[e.get[t, "fruit"], 1], "name"], "yes"], "toml round trip"];
        e.clear[];

        // YAML
        sp.clear[];
        yaml::write[d, root, w];
        check[strings::equal[written[buf[..], sp.used[]], "title: \"a: b\"\nn: 3\nserver:\n  port: 80\n  tls:\n    \"on\": true\nfruit:\n  -\n    name: apple\n  -\n    name: \"yes\"\nr: 0.1\nlist:\n  - 1\n  -\n    - 2\n    - 3\n"], "yaml text"];
        match yaml::parse[e, written[buf[..], sp.used[]], a] { Ok[r] => { set t = r; }, Err[x] => { check[false, "yaml reparse"]; }, };
        check[text_is[e, e.get[t, "title"], "a: b"] && text_is[e, e.get[e.at[e.get[t, "fruit"], 1], "name"], "yes"] && e.as_int[e.at[e.at[e.get[t, "list"], 1], 1]] == 3, "yaml round trip"];
        e.clear[];

        // XML (an element tree: parse one, write it, parse it again)
        sp.clear[];
        match xml::parse[d, "<a x=\"1 &amp; &quot;2&quot;\"><b>t &lt; u</b><b/><c>mixed <i>in</i> text</c></a>", a] { Ok[r] => { set root = r; }, Err[x] => { check[false, "xml in"]; }, };
        xml::write[d, root, w];
        check[strings::equal[written[buf[..], sp.used[]], "<a x=\"1 &amp; &quot;2&quot;\"><b>t &lt; u</b><b/><c>mixed <i>in</i> text</c></a>\n"], "xml text"];
        match xml::parse[e, written[buf[..], sp.used[]], a] { Ok[r] => { set t = r; }, Err[x] => { check[false, "xml reparse"]; }, };
        check[text_is[e, e.path[t, "a.@x"], "1 & \"2\""] && text_is[e, e.get[e.at[e.get[t, "a"], 1], "#text"], "t < u"], "xml round trip"];
        sp.clear[];
        xml::write_pretty[d, root, w, 2];
        check[strings::equal[written[buf[..], sp.used[]], "<a x=\"1 &amp; &quot;2&quot;\">\n  <b>t &lt; u</b>\n  <b/>\n  <c>mixed <i>in</i> text</c>\n</a>\n"], "xml pretty"];

        d.deinit[];
        e.deinit[];
    };
}

func main[] {
    expr a = page::page_allocator[];
    mut d = document::document_new[a];

    // ---- JSON ----
    expr src = "{\"name\": \"sigma\", \"tags\": [\"a\", \"b\\n\"], \"pi\": 3.14159, \"n\": -7, \"ok\": true, \"none\": null}";
    mut root: i64 = 0 - 1;
    match json::parse[d, src] { Ok[r] => { set root = r; }, Err[e] => { check[false, "json parse"]; }, };
    check[d.kind[root] == document::TABLE && d.len[root] == 6, "json root"];
    check[text_is[d, d.get[root, "name"], "sigma"], "json string"];
    check[d.as_int[d.get[root, "n"]] == 0 - 7 && d.as_float[d.get[root, "pi"]] == 3.14159, "json numbers"];
    check[d.as_bool[d.get[root, "ok"]] && d.is_null[d.get[root, "none"]], "json literals"];
    check[text_is[d, d.at[d.get[root, "tags"], 1], "b\n"], "json escape"];
    json::write[d, root, writer::stdout[]];
    io::print["\n"];
    match json::parse[d, "[1, 2,]"] { Ok[r] => { check[false, "json trailing comma accepted"]; }, Err[e] => {}, };
    check[d.err_code == document::E_CHAR && d.err_offset == 6, "json error position"];
    match json::parse[d, "\"\\ud800\""] { Ok[r] => { check[false, "lone surrogate accepted"]; }, Err[e] => {}, };

    // ---- TOML ----
    d.clear[];
    expr tsrc = "title = \"demo\"\n[server]\nport = 8_080\nhosts = [\"a\", 'b']\n[[fruit]]\nname = \"apple\"\n[[fruit]]\nname = \"pear\"\n[time]\nat = 1979-05-27T07:32:00Z\nratio = 6.626e-34\n";
    match toml::parse[d, tsrc, a] { Ok[r] => { set root = r; }, Err[e] => { check[false, "toml parse"]; }, };
    check[d.as_int[d.path[root, "server.port"]] == 8080, "toml int"];
    check[text_is[d, d.at[d.path[root, "server.hosts"], 1], "b"], "toml literal string"];
    check[d.len[d.get[root, "fruit"]] == 2 && text_is[d, d.get[d.at[d.get[root, "fruit"], 1], "name"], "pear"], "toml array of tables"];
    check[d.kind[d.path[root, "time.at"]] == document::DATETIME, "toml datetime"];
    check[d.as_float[d.path[root, "time.ratio"]] == 6.626e-34, "toml float"];
    match toml::parse[d, "[a]\nx = 1\n[a]\n", a] { Ok[r] => { check[false, "toml redefinition accepted"]; }, Err[e] => {}, };
    check[d.err_code == document::E_REDEFINED, "toml redefinition code"];

    // ---- YAML ----
    d.clear[];
    expr ysrc = "base: &b\n  image: nginx\n  replicas: 2\nprod:\n  <<: ignored\n  copy: *b\nlist:\n- one\n- {k: v}\n- |\n  line1\n  line2\nfolded: >-\n  a\n  b\nnums: [0x1F, .inf, ~]\n";
    match yaml::parse[d, ysrc, a] { Ok[r] => { set root = r; }, Err[e] => { check[false, "yaml parse"]; }, };
    check[text_is[d, d.path[root, "base.image"], "nginx"] && d.as_int[d.path[root, "base.replicas"]] == 2, "yaml mapping"];
    check[text_is[d, d.path[root, "prod.copy.image"], "nginx"], "yaml alias"];
    expr ylist = d.get[root, "list"];
    check[d.len[ylist] == 3 && text_is[d, d.get[d.at[ylist, 1], "k"], "v"], "yaml flow in block"];
    check[text_is[d, d.at[ylist, 2], "line1\nline2\n"], "yaml literal"];
    check[text_is[d, d.get[root, "folded"], "a b"], "yaml folded strip"];
    expr nums = d.get[root, "nums"];
    check[d.as_int[d.at[nums, 0]] == 31 && d.as_float[d.at[nums, 1]] > 1e308 && d.is_null[d.at[nums, 2]], "yaml core schema"];
    match yaml::parse_stream[d, "--- 1\n--- 2\n...\n", a] { Ok[r] => { check[d.len[r] == 2, "yaml stream"]; }, Err[e] => { check[false, "yaml stream"]; }, };
    match yaml::parse[d, "a: b: c\n", a] { Ok[r] => { check[false, "yaml nested inline map accepted"]; }, Err[e] => {}, };

    // ---- XML ----
    d.clear[];
    expr xsrc = "<?xml version=\"1.0\"?>\n<!DOCTYPE c [<!ENTITY who \"world\">]>\n<c><item id=\"1\">hello &who; &amp; <![CDATA[<raw>]]></item><item id=\"2\"/></c>";
    match xml::parse[d, xsrc, a] { Ok[r] => { set root = r; }, Err[e] => { check[false, "xml parse"]; }, };
    expr c0 = d.get[root, "c"];
    check[d.len[c0] == 2, "xml children"];
    check[text_is[d, d.get[d.at[c0, 0], "@id"], "1"] && text_is[d, d.get[d.at[c0, 0], "#text"], "hello world & <raw>"], "xml text"];
    check[text_is[d, d.path[root, "c.item.@id"], "2"], "xml path"];
    match xml::parse[d, "<a><b></a></b>", a] { Ok[r] => { check[false, "xml mismatched tags accepted"]; }, Err[e] => {}, };
    check[d.err_code == document::E_TAG, "xml tag error"];

    // ---- INI ----
    d.clear[];
    match ini::parse[d, "top = 1\n[db]\nhost = localhost ; dev\nport: 5432\nmotd = hello\n  world\n"] {
        Ok[r] => { set root = r; },
        Err[e] => { check[false, "ini parse"]; },
    };
    check[text_is[d, d.get[root, "top"], "1"] && text_is[d, d.path[root, "db.host"], "localhost"], "ini values"];
    check[text_is[d, d.path[root, "db.port"], "5432"] && text_is[d, d.path[root, "db.motd"], "hello\nworld"], "ini colon / multi-line"];

    // ---- CSV ----
    d.clear[];
    match csv::parse_records[d, "a,b\n1,\"x, \"\"y\"\"\"\r\n2,\"multi\nline\"\n", 44] {
        Ok[r] => { set root = r; },
        Err[e] => { check[false, "csv parse"]; },
    };
    check[d.len[root] == 2 && text_is[d, d.get[d.at[root, 0], "b"], "x, \"y\""] && text_is[d, d.get[d.at[root, 1], "b"], "multi\nline"], "csv records"];

    // ---- floats ----
    mut buf: array[u8, 40];
    expr k1 = floatconv::format_f64[buf[..], 0.1];
    check[strings::equal[buf[0 until k1] as str, "0.1"], "format 0.1"];
    expr k2 = floatconv::format_f64[buf[..], 1e300];
    check[strings::equal[buf[0 until k2] as str, "1e+300"], "format 1e300"];
    match floatconv::parse_f64["2.2250738585072011e-308"] {
        Ok[f] => { check[floatconv::format_f64[buf[..], f] > 0 && strings::equal[buf[0 until floatconv::format_f64[buf[..], f]] as str, "2.225073858507201e-308"], "subnormal boundary"]; },
        Err[e] => { check[false, "parse_f64"]; },
    };

    // ---- writers: JSON in, each format out, parsed back ----
    writers[a];

    d.deinit[];
    io::print["ok\n"];
}
