// std::encoding::html: tokenizer, raw text elements, character references.
// flags: --test
// args: -q
// expect-out: test result: ok. 5 passed; 0 failed; 0 filtered out
use[std::encoding::html];
use[std::collections::text];
use[std::alloc::heap];

// a compact dump of every token: kind letter, body, attrs
func dump_r[s: str] return[own str!_] {
    mut tz = html::tokenizer_new[heap::default_allocator[]];
    mut t  = html::token_new[];
    mut b  = text::builder_new[heap::default_allocator[]];
    limit[tz.next[s, t]] {
        if[t.kind == html::TEXT] {
            if[t.raw] { b.append["R("]?; } else { b.append["T("]?; };
        };
        if[t.kind == html::START] { b.append["S("]?; };
        if[t.kind == html::END] { b.append["E("]?; };
        if[t.kind == html::COMMENT] { b.append["C("]?; };
        if[t.kind == html::DOCTYPE] { b.append["D("]?; };
        if[t.kind == html::CDATA] { b.append["X("]?; };
        b.append[tz.text[s, t]]?;
        over[i = 0 until t.nattr] {
            b.append[" "]?;
            b.append[tz.attr_name[s, i]]?;
            if[tz.attr_has_value[i]] {
                b.append["="]?;
                b.append[tz.attr_value[s, i]]?;
            };
        };
        if[t.self_closing] { b.append["/"]?; };
        b.append[")"]?;
    };
    tz.deinit[];
    expr r = b.to_owned[]?;
    b.release[];
    return Ok[r];
}

func dump_is[s: str, want: str] {
    match dump_r[s] {
        Ok[d] => {
            test::eq_str[d[..], want];
            text::free[d];
        },
        Err[e] => { test::check[false, "dump"]; },
    };
}

func unesc_is[s: str, in_attr: bool, want: str] {
    match html::unescape[s, in_attr] {
        Ok[d] => {
            test::eq_str[d[..], want];
            text::free[d];
        },
        Err[e] => { test::check[false, "unescape"]; },
    };
}

func test_tags[] {
    dump_is["<!DOCTYPE html><p class=\"a b\" id=x hidden>Hi <b>there</b></p>",
        "D(html)S(p class=a b id=x hidden)T(Hi )S(b)T(there)E(b)E(p)"];
    dump_is["<br/><img src='a.png' alt = \"&lt;x&gt;\" />", "S(br/)S(img src=a.png alt=&lt;x&gt;/)"];
    dump_is["<DIV Data-X=1>x</Div >", "S(DIV Data-X=1)T(x)E(Div)"];
    dump_is["<a href=/x/y>z</a>", "S(a href=/x/y)T(z)E(a)"];
}

func test_malformed[] {
    dump_is["a < b && c<3 </>", "T(a < b && c<3 )"];
    dump_is["<!-- hi -- there -->x<!---->y<!-->z", "C( hi -- there )T(x)C()T(y)C()T(z)"];
    dump_is["<?xml version=\"1.0\"?><!bogus>", "C(?xml version=\"1.0\"?)C(bogus)"];
    dump_is["<![CDATA[a<b]]>", "X(a<b)"];
    dump_is["<p unterminated", "S(p unterminated)"];
    dump_is["<!-- open", "C( open)"];
    dump_is["</3>", "C(3)"];
}

func test_raw[] {
    dump_is["<script>if (a < b && c</d) {}</script>x", "S(script)R(if (a < b && c</d) {})E(script)T(x)"];
    dump_is["<style>p>a{}</STYLE >", "S(style)R(p>a{})E(STYLE)"];
    dump_is["<title>a <b> &amp;</title>", "S(title)T(a <b> &amp;)E(title)"];
    dump_is["<textarea></textarea>", "S(textarea)E(textarea)"];
    dump_is["<script>no end", "S(script)R(no end)"];
    dump_is["<plaintext></plaintext><b>", "S(plaintext)R(</plaintext><b>)"];
}

func test_refs[] {
    unesc_is["a &amp; b &lt;c&gt; &quot;&#39;", false, "a & b <c> \"'"];
    unesc_is["&#x41;&#65;&#X1F600;", false, "AA\xF0\x9F\x98\x80"];
    unesc_is["&#128;&#0;&#xD800;", false, "\xE2\x82\xAC\xEF\xBF\xBD\xEF\xBF\xBD"];
    unesc_is["&copy 2026 &nbsp;x &mdash;", false, "\xC2\xA9 2026 \xC2\xA0x \xE2\x80\x94"];
    unesc_is["&unknown; & &;", false, "&unknown; & &;"];
    unesc_is["?a=1&copy=2", true, "?a=1&copy=2"];
    unesc_is["?a=1&copy=2", false, "?a=1\xC2\xA9=2"];
    unesc_is["&ampx", false, "&x"];
}

func test_lookup[] {
    expr s = "<a HREF=\"/one\" href=/two Title=t>";
    mut tz = html::tokenizer_new[heap::default_allocator[]];
    mut t  = html::token_new[];
    test::check[tz.next[s, t], "a token"];
    test::check[tz.name_is[s, t, "a"], "name"];
    expr i = tz.attr[s, t, "href"];
    test::eq_str[tz.attr_value[s, i], "/one"];
    test::eq[tz.attr[s, t, "rel"], -1];
    test::check[!tz.next[s, t], "end"];
    test::check[html::is_void["BR"] && !html::is_void["div"], "void"];
    tz.deinit[];
    mut b = text::builder_new[heap::default_allocator[]];
    match html::escape_into["<a href=\"x\">&'", b] {
        Ok[_] => {
            match b.to_owned[] {
                Ok[e] => {
                    test::eq_str[e[..], "&lt;a href=&quot;x&quot;&gt;&amp;&#39;"];
                    text::free[e];
                },
                Err[e] => {},
            };
        },
        Err[e] => {},
    };
    b.release[];
}
