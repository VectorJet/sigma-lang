// Incremental Server-Sent Events parsing across arbitrary byte boundaries.
// expect-out: sse-events 2 true true
// expect-out: sse-final true true
use[std::io];
use[std::core::strings];
use[std::http::sse];

store Capture {
    buffer_ptr: i64;
    cap: i64;
    mut len: i64;
    mut events: i64;
}

func capture[impl: i64, event: str] return[bool] {
    @unsafe {
        expr out = bitcast[impl, ptr[Capture]];
        if[out.len + (event.len as i64) + 1 > out.cap] {
            return false;
        };
        mut bytes = view[bitcast[out.buffer_ptr, ptr[u8]], out.cap];
        over[i = 0 until event.len] {
            set bytes[out.len + (i as i64)] = event[i];
        };
        set out.len += event.len as i64;
        set bytes[out.len] = 124;
        set out.len += 1;
        set out.events += 1;
        return true;
    };
}

func main[] {
    mut line: array[u8, 128];
    mut data: array[u8, 256];
    mut seen_buf: array[u8, 512];
    mut seen_ptr: i64 = 0;
    mut context: i64 = 0;
    @unsafe {
        set seen_ptr = bitcast[addr[seen_buf[0]], i64];
    };
    mut seen = Capture[buffer_ptr = seen_ptr, cap = 512, len = 0, events = 0];
    @unsafe { set context = bitcast[addr[seen], i64]; };
    mut parser = sse::parser_new[line[..], data[..], context, capture];

    // Split in CRLF, between field-name bytes, and inside the second data.
    expr a = ": heartbeat\r\nda" as slice[u8];
    expr b = "ta: first\r" as slice[u8];
    expr c = "\ndata: second\r\n\r\ndata: done\r\r" as slice[u8];
    expr ok = parser.feed[a] && parser.feed[b] && parser.feed[c];
    expr ended = parser.finish[];
    expr expected = "first\nsecond|done|";
    io::print[
        "sse-events ", seen.events, " ",
        strings::equal[seen_buf[0 until (seen.len as u64)] as str, expected],
        " ", ok && ended, "\n",
    ];

    mut line2: array[u8, 128];
    mut data2: array[u8, 256];
    mut seen_buf2: array[u8, 512];
    mut seen_ptr2: i64 = 0;
    @unsafe { set seen_ptr2 = bitcast[addr[seen_buf2[0]], i64]; };
    mut seen2 = Capture[buffer_ptr = seen_ptr2, cap = 512, len = 0, events = 0];
    mut context2: i64 = 0;
    @unsafe { set context2 = bitcast[addr[seen2], i64]; };
    mut parser2 = sse::parser_new[line2[..], data2[..], context2, capture];
    expr partial = "data: final\n" as slice[u8];
    expr fed = parser2.feed[partial];
    expr flushed = parser2.finish[];
    io::print[
        "sse-final ", strings::equal[seen_buf2[0 until (seen2.len as u64)] as str, "final|"],
        " ", fed && flushed, "\n",
    ];
}
