/*
 * std/http/sse — incremental Server-Sent Events framing (WHATWG event stream).
 *
 * Feed arbitrary network chunks to Parser.feed[]. It retains partial lines,
 * joins multiple data: fields with LF, dispatches on a blank line, and calls
 * the supplied event handler. The line and event-data storage belongs to the
 * caller and remains borrowed for the parser's lifetime.
 */

mode[functional];

store Parser {
    line_ptr:             i64;
    line_cap:             i64;
    data_ptr:             i64;
    data_cap:             i64;
    mut line_len:         i64;
    mut data_len:         i64;
    mut pending_cr:       bool;
    mut callback_context: i64;
    mut on_event:         func[i64, str] return[bool];
    mut overflow:         bool;

    // Process one completed line. A false return asks the transport to stop.
    private op line_done[self: noescape ptr[Parser]] return[bool] {
        @unsafe {
            mut line = view[bitcast[self.line_ptr, ptr[u8]], self.line_cap];
            mut data = view[bitcast[self.data_ptr, ptr[u8]], self.data_cap];
            mut len  = self.line_len;
            if[len == 0] {
                set self.line_len = 0;
                if[self.data_len == 0] { return true; };
                if[self.data_len > 0 && data[self.data_len - 1] == 10] {
                    set self.data_len -= 1;
                };
                expr event_data   = data[0 until (self.data_len as u64)] as str;
                set self.data_len = 0;
                return self.on_event[self.callback_context, event_data];
            };

            // Comments, event names, IDs and retry hints do not affect the data
            // payload. JSON APIs carry their event type inside the data object.
            if[len >= 5 && line[0] == 100 && line[1] == 97 &&
                line[2] == 116 && line[3] == 97 && line[4] == 58] {
                mut start: i64 = 5;
                if[start < len && line[start] == 32] { set start += 1; };
                expr count = len - start;
                if[self.data_len + count + 1 > self.data_cap] {
                    set self.overflow = true;
                    return false;
                };
                over[i = 0 until (count as u64)] {
                    set data[self.data_len + (i as i64)] = line[start + (i as i64)];
                };
                set self.data_len += count;
                set data[self.data_len] = 10;
                set self.data_len += 1;
            };
            set self.line_len = 0;
            return true;
        };
    }

    // Consume any byte slice; chunk boundaries may fall anywhere, including
    // in a UTF-8 sequence, a field name, or a CRLF pair.
    op feed[self: noescape ptr[Parser], bytes: slice[u8]] return[bool] {
        @unsafe {
            mut line = view[bitcast[self.line_ptr, ptr[u8]], self.line_cap];
            over[i = 0 until bytes.len] {
                expr c = bytes[i];
                if[self.pending_cr] {
                    set self.pending_cr = false;
                    if[c == 10] {
                        if[!self.line_done[]] { return false; };
                    } else {
                        if[!self.line_done[]] { return false; };
                        if[c == 13] {
                            set self.pending_cr = true;
                        } elif[c == 10] {
                            if[!self.line_done[]] { return false; };
                        } else {
                            if[self.line_len >= self.line_cap] {
                                set self.overflow = true;
                                return false;
                            };
                            set line[self.line_len] = c;
                            set self.line_len += 1;
                        };
                    };
                } elif[c == 13] {
                    set self.pending_cr = true;
                } elif[c == 10] {
                    if[!self.line_done[]] { return false; };
                } else {
                    if[self.line_len >= self.line_cap] {
                        set self.overflow = true;
                        return false;
                    };
                    set line[self.line_len] = c;
                    set self.line_len += 1;
                };
            };
            return true;
        };
    }

    // Dispatch a final data event when a peer closes without the last blank
    // line. An incomplete final line is discarded as required by SSE framing.
    op finish[self: noescape ptr[Parser]] return[bool] {
        @unsafe {
            mut data = view[bitcast[self.data_ptr, ptr[u8]], self.data_cap];
            if[self.pending_cr] {
                set self.pending_cr = false;
                if[!self.line_done[]] { return false; };
            };
            set self.line_len = 0;
            if[self.data_len == 0] { return true; };
            if[data[self.data_len - 1] == 10] { set self.data_len -= 1; };
            expr event_data   = data[0 until (self.data_len as u64)] as str;
            set self.data_len = 0;
            return self.on_event[self.callback_context, event_data];
        };
    }
}

func parser_new[
    line: mut slice[u8],
    data: mut slice[u8],
    callback_context: i64,
    on_event: func[i64, str] return[bool],
] return[Parser] {
    @unsafe {
        return Parser[
            line_ptr = bitcast[addr[line[0]], i64],
            line_cap = line.len as i64,
            data_ptr = bitcast[addr[data[0]], i64],
            data_cap = data.len as i64,
            line_len = 0,
            data_len = 0,
            pending_cr = false,
            callback_context = callback_context,
            on_event = on_event,
            overflow = false,
        ];
    };
}

// Adapter for std::http::Client.do_stream's byte-chunk callback.
func stream_callback[impl: i64, bytes: slice[u8]] return[bool] {
    @unsafe {
        expr parser = bitcast[impl, ptr[Parser]];
        return parser.feed[bytes];
    };
}
