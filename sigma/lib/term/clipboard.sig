/*
 * term/clipboard — a replaceable clipboard backend with an OSC 52 adapter.
 *
 * Copy is an explicit write through the selected backend. OSC 52 reads are
 * requests: terminals may deny or ignore them. After requesting a read, poll
 * the session and inspect clipboard_has_text/text; no read is assumed to have
 * succeeded until a valid terminal response arrives.
 *
 * The OSC 52 adapter is bounded to 3000 UTF-8 bytes because the terminal input
 * parser deliberately caps a single control string at 4096 bytes. This keeps
 * reads within the same parser limit instead of silently truncating replies.
 */
mode[functional];
use[max from std::core::order];
use[std::alloc::heap];
use[std::crypto::base64];
use[term::session];

const MAX_CLIPBOARD: i64 = 3000;

private func alloc[n: i64] return[i64] {
    @unsafe {
        match heap::malloc[max[n, 1]] {
            Ok[p] => { return bitcast[p, i64]; },
            Err[e] => { return 0; },
        };
    }
}

// Caller-owned output; returns encoded bytes, or -1 when too large / failed.
func encode_text_into[text: str, dst: mut slice[u8]] return[i64] {
    if[text.len as i64 > MAX_CLIPBOARD] { return 0 - 1; };
    match base64::encode[text as slice[u8], dst, base64::Alphabet.Standard] {
        Ok[n] => { return n; },
        Err[e] => { return 0 - 1; },
    };
}

private func byte_at[s: str, i: i64] return[i64] {
    @unsafe { return s[i] as i64; }
}

// Decode a complete terminal OSC 52 reply into caller-owned storage.
// Accepts BEL, 7-bit ST and UTF-8 encoded C1 ST terminators.
func decode_response[reply: str, dst: mut slice[u8]] return[i64] {
    expr n = reply.len as i64;
    if[n < 8 || reply[0] != 27 || reply[1] != 93 || reply[2] != 53 || reply[3] != 50 || reply[4] != 59] { return 0 - 1; };
    mut sep: i64 = 5;
    limit[sep < n && byte_at[reply, sep] != 59][sep += 1] {};
    if[sep >= n] { return 0 - 1; };
    mut end = n;
    if[byte_at[reply, end - 1] == 7] {
        set end -= 1;
    } elif[end >= 2 && byte_at[reply, end - 2] == 27 && byte_at[reply, end - 1] == 92] {
        set end -= 2;
    } elif[end >= 2 && byte_at[reply, end - 2] == 194 && byte_at[reply, end - 1] == 156] {
        set end -= 2;
    } else {
        return 0 - 1;
    };
    expr payload = reply[((sep + 1) as u64) until (end as u64)];
    if[payload.len as i64 > base64::encoded_len[MAX_CLIPBOARD, base64::Alphabet.Standard]] { return 0 - 1; };
    match base64::decode[payload, dst, base64::Alphabet.Standard] {
        Ok[k] => { return k; },
        Err[e] => { return 0 - 1; },
    };
}

store Osc52Backend {
    mut session:          i64;
    mut scratch:          i64;
    mut scratch_capacity: i64;
}

store Clipboard {
    mut context:    i64;
    mut write_fn:   func[i64, str] return[bool];
    mut request_fn: func[i64] return[bool];

    op copy[self: noescape ptr[Clipboard], text: str] return[bool] {
        if[text.len as i64 > MAX_CLIPBOARD] { return false; };
        return self.write_fn[self.context, text];
    }

    // Starts a read. The result, when supported, arrives asynchronously via
    // the session's clipboard_text accessor after a subsequent poll.
    op request_paste[self: noescape ptr[Clipboard]] return[bool] {
        return self.request_fn[self.context];
    }
}

private func osc52_write[context: i64, text: str] return[bool] {
    @unsafe {
        expr backend = bitcast[context, ptr[Osc52Backend]];
        expr sp      = bitcast[backend.session, ptr[session::session]];
        expr dst     = view[bitcast[backend.scratch, ptr[u8]], backend.scratch_capacity] as mut slice[u8];
        match base64::encode[text as slice[u8], dst, base64::Alphabet.Standard] {
            Ok[n] => {
                expr prefix = "\x1b]52;c;";
                expr suffix = "\x1b\\";
                sp.write[bitcast[prefix.data, i64], prefix.len as i64];
                sp.write[backend.scratch, n];
                sp.write[bitcast[suffix.data, i64], suffix.len as i64];
                return true;
            },
            Err[e] => { return false; },
        };
    }
}

private func osc52_request[context: i64] return[bool] {
    @unsafe {
        expr backend = bitcast[context, ptr[Osc52Backend]];
        expr sp      = bitcast[backend.session, ptr[session::session]];
        sp.begin_clipboard_request[];
        expr request = "\x1b]52;c;?\x1b\\";
        sp.write[bitcast[request.data, i64], request.len as i64];
        return true;
    }
}

func osc52[sp: noescape ptr[session::session]] return[Clipboard] {
    @unsafe {
        expr raw                     = alloc[24];
        expr backend                 = bitcast[raw, ptr[Osc52Backend]];
        set backend.session          = bitcast[sp, i64];
        set backend.scratch_capacity = base64::encoded_len[MAX_CLIPBOARD, base64::Alphabet.Standard];
        set backend.scratch          = alloc[backend.scratch_capacity];
        return Clipboard[
            context = bitcast[backend, i64],
            write_fn = osc52_write,
            request_fn = osc52_request,
        ];
    }
}
