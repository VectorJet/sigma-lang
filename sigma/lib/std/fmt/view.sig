/*
 * std/fmt/view — allocation-free string views and a small forward cursor.
 *
 * Inspired by nob.h's Nob_String_View chop helpers. Sigma strings are already
 * pointer+length views, so the cursor only carries an offset; chopping never
 * copies or allocates.
 */

mode[functional];

use[std::core::strings];

store Cursor {
    private text: str;
    mut pos:      i64;

    op offset[self: Cursor] return[i64] {
        return self.pos;
    }

    op remaining[self: Cursor] return[str] {
        return self.text[self.pos until self.text.len];
    }

    op is_empty[self: Cursor] return[bool] {
        return self.pos >= (self.text.len as i64);
    }

    // The next byte, or -1 at end of input.
    op peek[self: Cursor] return[i64] {
        if[self.pos >= (self.text.len as i64)] {
            return 0 - 1;
        };
        return self.text[self.pos] as i64;
    }

    // Consume and return the next byte, or -1 at end of input.
    op next_byte[self: Cursor] return[i64] {
        expr c = self.peek[];
        if[c >= 0] {
            set self.pos += 1;
        };
        return c;
    }

    op skip[self: Cursor, n: i64] return[bool] {
        if[n < 0 || self.pos + n > (self.text.len as i64)] {
            return false;
        };
        set self.pos += n;
        return true;
    }

    // Remove and return up to n bytes from the front of the remaining view.
    op chop_left[self: Cursor, n: i64] return[str] {
        mut count = n;
        if[count < 0] { set count = 0; };
        if[count > (self.text.len as i64) - self.pos] {
            set count = (self.text.len as i64) - self.pos;
        };
        expr start = self.pos;
        set self.pos += count;
        return self.text[start until self.pos];
    }

    // Remove and return bytes up to delimiter. The delimiter is consumed
    // when present; otherwise the rest of the input is returned.
    op chop_until[self: Cursor, delimiter: u8] return[str] {
        expr start = self.pos;
        limit[self.pos < (self.text.len as i64) && self.text[self.pos] != delimiter][self.pos += 1] {};
        expr end = self.pos;
        if[self.pos < (self.text.len as i64)] {
            set self.pos += 1;
        };
        return self.text[start until end];
    }

    op starts_with[self: Cursor, prefix: str] return[bool] {
        return strings::starts_with[self.remaining[], prefix];
    }

    // Chop a prefix only when it matches; otherwise leave the cursor intact.
    op chop_prefix[self: Cursor, prefix: str] return[bool] {
        if[!self.starts_with[prefix]] {
            return false;
        };
        set self.pos += prefix.len as i64;
        return true;
    }
}

func cursor_new[text: str] return[Cursor] {
    return Cursor[text = text, pos = 0];
}

func starts_with[text: str, prefix: str] return[bool] {
    return strings::starts_with[text, prefix];
}

func ends_with[text: str, suffix: str] return[bool] {
    return strings::ends_with[text, suffix];
}

// Count UTF-8 code points, not bytes. This is a formatting width measure,
// not terminal display-cell width (combining and wide East Asian characters
// still count as one code point).
func utf8_len[text: str] return[i64] {
    mut count: i64 = 0;
    mut i: i64     = 0;
    limit[i < (text.len as i64)][i += 1] {
        expr c = text[i] as u8;
        if[(c & 192) != 128] {
            set count += 1;
        };
    };
    return count;
}

// Return the byte offset of the first `count` UTF-8 code points.
func utf8_prefix_bytes[text: str, count: i64] return[i64] {
    if[count <= 0] { return 0; };
    mut seen: i64 = 0;
    mut i: i64    = 0;
    limit[i < (text.len as i64)] {
        expr c = text[i] as u8;
        if[(c & 192) != 128] {
            if[seen == count] {
                return i;
            };
            set seen += 1;
        };
        set i += 1;
    };
    return text.len as i64;
}
