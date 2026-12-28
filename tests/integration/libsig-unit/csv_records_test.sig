// std::encoding::csv, a record at a time: the rows, fields and errors of parse,
// for a text and for a reader that gives a few bytes at a time.
// flags: --test
// args: -q
// expect-out: test result: ok. 6 passed; 0 failed; 0 filtered out
use[std::alloc::allocator];
use[std::alloc::heap];
use[std::core::strings];
use[std::encoding::csv];
use[std::encoding::document];
use[std::io::reader];

const COMMA: u8 = 44;

// a source of the text, at most step bytes a read; it fails at byte broken_at
store trickle {
    text:      str;
    step:      i64;
    broken_at: i64;
    mut at_:   i64;
}

@unsafe func trickle_read[impl: i64, buf: i64, len: i64] return[i64] {
    expr t = bitcast[impl, ptr[trickle]];
    if[t.at_ >= t.broken_at] { return -5; };
    expr out   = view[bitcast[buf, ptr[u8]], len];
    mut n: i64 = 0;
    limit[n < len && n < t.step && t.at_ < (t.text.len as i64)] {
        set out[n] = t.text[t.at_];
        set t.at_ += 1;
        set n += 1;
    };
    return n;
}

func trickle_of[t: noescape ptr[trickle]] return[reader::reader] {
    @unsafe { return reader::reader_new[bitcast[t, i64], trickle_read]; };
}

// is there another record?
func more[r: inout ptr[csv::record_reader]] return[bool] {
    match r.next[] {
        Ok[on] => { return on; },
        Err[e] => { return false; },
    };
}

func code_of[e: csv::ReadError] return[i64] {
    match e {
        csv::ReadError.Syntax => return 1,
        csv::ReadError.OutOfMemory => return 2,
        csv::ReadError.Io => return 3,
    };
}

// does r give the rows of parse, and at the end what parse ended with?
func agrees[r: inout ptr[csv::record_reader], d: inout document::document, text: str] return[bool] {
    d.clear[];
    mut rows  = document::NONE;
    mut fails = false;
    match csv::parse[d, text, COMMA] {
        Ok[x] => { set rows = x; },
        Err[e] => { set fails = true; },
    };
    // the rows before an error are in the tree too: its first node
    if[fails] { set rows = 0; };
    mut row = d.first[rows];
    limit {
        mut on = false;
        match r.next[] {
            Ok[more] => { set on = more; },
            Err[e] => { return fails && code_of[e] == 1 && r.err_code == d.err_code && r.err_offset == d.err_offset; },
        };
        if[!on] { return !fails && row == document::NONE; };
        if[row == document::NONE || r.count[] != d.len[row] || r.offset[] != d.flags[row]] { return false; };
        mut f = d.first[row];
        over[i = 0 until r.count[]] {
            if[!strings::equal[r.field[i], d.text_of[f]]] { return false; };
            set f = d.next[f];
        };
        set row = d.next[row];
    };
}

// text read whole, and step bytes at a time
func same_both_ways[d: inout document::document, text: str, step: i64] return[bool] {
    @unsafe {
        mut whole = csv::records[heap::default_allocator[], text, COMMA];
        defer whole.deinit[];
        mut t     = trickle[text = text, step = step, broken_at = 1 << 40, at_ = 0];
        mut parts = csv::records_from[heap::default_allocator[], trickle_of[addr[t]], COMMA];
        defer parts.deinit[];
        return agrees[addr[whole], d, text] && agrees[addr[parts], d, text];
    };
}

func test_fixed[] {
    mut d = document::document_new[heap::default_allocator[]];
    defer d.deinit[];
    over[step = 1 until 12] {
        test::check[same_both_ways[d, "", step], "nothing"];
        test::check[same_both_ways[d, "\n", step], "an empty line"];
        test::check[same_both_ways[d, "a,b\r\nc,d\r\n", step], "CRLF"];
        test::check[same_both_ways[d, "a,b,\n,\n\"\",x", step], "empty fields"];
        test::check[same_both_ways[d, "\"a \"\"b\"\", c\",\"\"\"\"\"\",\"line\nbreak\"\r\nlast", step], "quotes"];
        test::check[same_both_ways[d, "37°36'37.8\"N,a\rb,c\r", step], "a quote and a CR in a plain field"];
        test::check[same_both_ways[d, "\xEF\xBB\xBFname,x\n1,2\n", step], "a byte order mark"];
        test::check[same_both_ways[d, "\xEF\xBB", step], "a part of one"];
        test::check[same_both_ways[d, "a,b\nc,\"d\"e\n", step], "text after the quotes"];
        test::check[same_both_ways[d, "a,b\nc,\"d\"\re", step], "a CR after the quotes"];
        test::check[same_both_ways[d, "a,b\nc,\"d\"\"", step], "quotes left open"];
    };
}

// every short text of these bytes that a simple generator comes to
func test_random[] {
    mut d = document::document_new[heap::default_allocator[]];
    defer d.deinit[];
    expr bytes_ = "a,\"\n\r,\"bc\n\x01,\"-";
    mut buf: array[u8, 64];
    mut seed: u64 = 12345;
    mut wrong     = 0;
    over[round = 0 until 12000] {
        set seed = seed *% 6364136223846793005 +% 1442695040888963407;
        expr len = (seed >> 58) as i64;
        over[i = 0 until len] {
            set seed   = seed *% 6364136223846793005 +% 1442695040888963407;
            set buf[i] = bytes_[(seed >> 40) % bytes_.len];
        };
        if[!same_both_ways[d, buf[0 until len] as str, 1 + (round as i64) % 9]] { set wrong += 1; };
    };
    test::eq[wrong, 0];
}

// a record longer than the window, with more fields than the first table holds
func test_long[] {
    expr a = heap::default_allocator[];
    mut big: array[u8, 300000];
    over[i = 0 until 300000] {
        set big[i] = 120;
        if[i % 1000 == 999] { set big[i] = COMMA; };
    };
    // a quoted field of 100000 bytes, half of them doubled quotes
    set big[100999] = COMMA;
    set big[101000] = 34;
    over[i = 101001 until 201001] { set big[i] = 34; };
    set big[201001] = 34;
    set big[201002] = COMMA;
    set big[250000] = 10;
    mut d = document::document_new[a];
    defer d.deinit[];
    test::check[same_both_ways[d, big[..] as str, 1 << 20], "whole windows"];
    test::check[same_both_ways[d, big[..] as str, 777], "777 bytes at a time"];
}

func test_header[] {
    mut r = csv::records[heap::default_allocator[], "id;name\n7;Ada\n", 59];
    defer r.deinit[];
    test::check[more[addr[r]], "the header"];
    expr name = r.find["name"];
    test::eq[name, 1];
    test::eq[r.find["age"], -1];
    test::check[more[addr[r]], "a record"];
    test::check[strings::equal[r.field[name], "Ada"], "the field by its name"];
    test::eq[r.offset[], 8];
    test::check[!more[addr[r]], "the end"];
    test::check[!more[addr[r]], "still the end"];
}

// what came before a failing read is given, the failure again and again
func test_read_error[] {
    @unsafe {
        mut t = trickle[text = "a,b\nc,d\n", step = 3, broken_at = 6, at_ = 0];
        mut r = csv::records_from[heap::default_allocator[], trickle_of[addr[t]], COMMA];
        defer r.deinit[];
        test::check[more[addr[r]], "the first record"];
        over[k = 0 until 2] {
            match r.next[] {
                Ok[on] => { test::check[false, "a record after the failure"]; },
                Err[e] => { test::eq[code_of[e], 3]; },
            };
        };
    };
}

func test_no_memory[] {
    mut r = csv::records[allocator::failing[], "a,b\n", COMMA];
    defer r.deinit[];
    match r.next[] {
        Ok[on] => { test::check[false, "a record without memory"]; },
        Err[e] => { test::eq[code_of[e], 2]; },
    };
}
