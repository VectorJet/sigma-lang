// term::text: width, strip, pad, truncate and wrap.
// flags: --test -C internals
// args: -q
// expect-out: test result: ok. 15 passed; 0 failed; 0 filtered out
use[std::io::writer];
use[term::text];

mut BUF: array[u8, 512];
mut SK: writer::sink = writer::sink[buf = 0, cap = 0, len = 0];

// an empty sink's writer
func fresh[] return[writer::writer] {
    @unsafe {
        set SK = writer::sink_new[bitcast[addr[BUF[0]], i64], 512];
        return writer::sink_writer[bitcast[addr[SK], i64]];
    };
}

// the sink holds want
func got[want: str] {
    @unsafe {
        expr p = addr[SK];
        test::eq_str[p.text[], want];
    };
}

func test_strip[] {
    text::strip[fresh[], "\x1b[1mbold\x1b[0m and \x1b]8;;u\x07link\x1b]8;;\x07"];
    got["bold and link"];
}

func test_pad[] {
    text::pad[fresh[], "ab", 5, text::ALIGN_LEFT];
    got["ab   "];
    text::pad[fresh[], "日", 5, text::ALIGN_RIGHT];
    got["   日"];
    text::pad[fresh[], "\x1b[1mab\x1b[0m", 6, text::ALIGN_CENTER];
    got["  \x1b[1mab\x1b[0m  "];
    text::pad[fresh[], "toolong", 3, text::ALIGN_LEFT];
    got["toolong"];
}

func test_truncate[] {
    text::truncate[fresh[], "hello world", 8, "…"];
    got["hello w…"];
    text::truncate[fresh[], "short", 8, "…"];
    got["short"];
    text::truncate[fresh[], "\x1b[31mred text\x1b[0m", 5, "…"];
    got["\x1b[31mred …\x1b[0m"];
    text::truncate[fresh[], "日本語です", 5, "…"];
    got["日本…"];
}

func test_wrap[] {
    text::wrap[fresh[], "the quick brown fox jumps", 10];
    got["the quick\nbrown fox\njumps"];
    text::wrap[fresh[], "abcdefghij klm", 4];
    got["abcd\nefgh\nij\nklm"];
    text::wrap[fresh[], "a  b\nc", 10];
    got["a b\nc"];
    text::wrap[fresh[], "\x1b[1mbold\x1b[0m word", 4];
    got["\x1b[1mbold\x1b[0m\nword"];
}

func test_width[] {
    test::eq[text::width[""], 0];
    test::eq[text::width["abc"], 3];
    test::eq[text::width["日本語"], 6];
    test::eq[text::width["\x1b[1;31mred\x1b[0m"], 3];
    test::eq[text::width["\x1b]8;;http://x\x07link\x1b]8;;\x1b\\"], 4];
    test::eq[text::width["e\xcc\x81"], 1];
    test::eq[text::width["🦄"], 2];
    test::eq[text::width["a\tb"], 2];
    test::eq[text::width["\xe2\x80\x8b"], 0];
    test::eq[text::width["한"], 2];
}

func test_control_strings[] {
    // Kitty graphics use APC; terminal protocols also use DCS, SOS and PM.
    // Their payloads are invisible and must not affect text geometry.
    test::eq[text::width["\x1b_Ga=T,f=24;AAAA\x1b\\x"], 1];
    test::eq[text::width["\x1bP1$r0m\x1b\\x"], 1];
    test::eq[text::width["\x1bXignored\x1b\\x"], 1];
    test::eq[text::width["\x1b^ignored\x1b\\x"], 1];
    // An unterminated control string consumes the rest of the input.
    test::eq[text::width["\x1b_Gunterminated payload"], 0];
    text::strip[fresh[], "a\x1b_Ga=T;payload\x1b\\b"];
    got["ab"];
    // C1 CSI and control strings, encoded as UTF-8, are also zero-width.
    test::eq[text::width["\xC2\x9B31mx"], 1];
    test::eq[text::width["\xC2\x9D8;;u\xC2\x9Cx"], 1];
    test::eq[text::width["\xC2\x908p1\xC2\x9Cx"], 1];
    test::eq[text::width["\xC2\x98payload\xC2\x9Cx"], 1];
    test::eq[text::width["\xC2\x9Epayload\xC2\x9Cx"], 1];
    test::eq[text::width["\xC2\x9Fpayload\x1b\\x"], 1];
    test::eq[text::width["\xC2\x9Dpayload\x07x"], 1];
    test::eq[text::width["\xC2\x9Cz"], 1];
    text::strip[fresh[], "a\xC2\x9D8;;u\xC2\x9Cb"];
    got["ab"];
}

func test_graphemes[] {
    // a letter and a combining accent; skin tone; a ZWJ family; a flag; VS16; CRLF
    test::eq[text::cluster_end["e\xcc\x81x", 0], 3];
    test::eq[text::width["e\xcc\x81"], 1];
    test::eq[text::width["👍🏽"], 2];
    test::eq[text::cluster_end["👨‍👩‍👧", 0], 18];
    test::eq[text::width["👨‍👩‍👧"], 2];
    test::eq[text::width["🇯🇵🇫🇷"], 4];
    test::eq[text::width["❤️"], 2];
    test::eq[text::width["❤"], 1];
    test::eq[text::width["1️⃣"], 2];
    test::eq[text::width["#️⃣"], 2];
    test::eq[text::width["*️⃣"], 2];
    test::eq[text::width["1⃣"], 1];
    test::eq[text::cluster_end["\r\nx", 0], 2];
    // decomposed Hangul: one syllable of three jamo
    test::eq[text::width["\xe1\x84\x92\xe1\x85\xa1\xe1\x86\xab"], 2];
}

func test_emoji_presentation[] {
    test::eq[text::width["🇦"], 2];
    test::eq[text::width["⌚"], 2];
    test::eq[text::width["⌚︎"], 1];
}

func test_emoji_sequences[] {
    test::eq[text::width["👩‍💻"], 2];
    test::eq[text::width["✌"], 1];
    test::eq[text::width["a🏻"], 3];
    test::eq[text::width["😀🏻"], 4];
    test::eq[text::width["✌🏻"], 2];
}

func test_devanagari_width[] {
    test::eq[text::width["क्ष"], 2];
    test::eq[text::width["नमस्ते"], 4];
}

func test_thai_width[] {
    test::eq[text::width["กำ"], 2];
}

func test_halfwidth_kana[] {
    test::eq[text::width["ﾊﾞ"], 2];
}

func test_zwj_conjunct[] {
    test::eq[text::width["क्‍ष"], 1];
}

func test_prepend_width[] {
    test::eq[text::width["\xd8\x80abc"], 4];
    test::eq[text::width["\xd8\x80你"], 2];
    test::eq[text::width["\xd8\x80❤️"], 2];
    test::eq[text::width["\xd8\x80⌚︎"], 2];
}

func test_hangul_jamo_width[] {
    test::eq[text::width["ᄀ"], 2];
    test::eq[text::width["ᅡ"], 1];
    test::eq[text::width["ᆨ"], 1];
    test::eq[text::width["각"], 2];
    test::eq[text::width["ᅡᅡᅡ"], 1];
    test::eq[text::width["ᆨᆨ"], 1];
}
