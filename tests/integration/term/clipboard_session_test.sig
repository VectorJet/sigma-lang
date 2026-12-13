// term::session OSC 52 lifecycle: explicit request, valid reply and clearing.
// flags: --test
// args: -q
use[term::session];

func test_explicit_request_gate[] {
    mut state = session::session_new[];
    expr s = addr[state];
    test::check[!s.accept_clipboard_reply["\x1b]52;c;aGVsbG8=\x07"], "unsolicited clipboard reply is ignored"];
    test::check[!s.clipboard_has_text[], "unsolicited text is not exposed"];
    s.begin_clipboard_request[];
    test::check[s.accept_clipboard_reply["\x1b]52;c;aGVsbG8=\x07"], "requested OSC 52 response is accepted"];
    test::check[s.clipboard_has_text[], "response marks clipboard ready"];
    test::eq_str[s.clipboard_text[], "hello"];
    test::check[!s.accept_clipboard_reply["\x1b]52;c;U2lnbWE=\x07"], "one request consumes one response"];
    s.clear_clipboard[];
    test::check[!s.clipboard_has_text[], "clearing removes available clipboard text"];
    s.begin_clipboard_request[];
    test::check[!s.accept_clipboard_reply["\x1b]52;c;invalid?\x07"], "invalid Base64 does not satisfy request"];
    test::check[!s.clipboard_has_text[], "invalid data remains unavailable"];
}
