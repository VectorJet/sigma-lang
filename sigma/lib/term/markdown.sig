/*
 * term/markdown — Markdown drawn into a screen buffer, with streaming
 * (after opentui's MarkdownRenderable).
 *
 * Blocks: ATX and setext headings, paragraphs (soft breaks join, two
 * trailing spaces or a backslash break), fenced code (highlighted by
 * term::highlight from the info string), block quotes, bullet / ordered /
 * task lists, thematic breaks and pipe tables (drawn by term::texttable,
 * with column alignment). Quotes and list items are containers: any block
 * can sit inside them (a fence in a list item, a list in a quote, a quote
 * in a list item), nested to any depth; each block remembers its quote
 * depth and indentation and is drawn with the bars and indent of its
 * containers. Inline: **strong**, *emphasis*, ~~strike~~, `code`,
 * [links](url) as OSC 8 hyperlinks, <autolinks>, backslash escapes. With
 * conceal on (the default) markers are hidden; off, they show dimmed.
 *
 * Streaming: append[] pieces as they arrive with streaming on. The last,
 * unfinished line shows as far as it is decided: a line that could still
 * become a table row, a fence or a setext underline waits for its end, and
 * an emphasis or code span still open in the last block draws as if it had
 * closed. finish[] ends the stream; the document then draws exactly as the
 * same text given at once.
 *
 * Work is incremental: an append re-parses only from the last top-level
 * block that follows a blank line (everything before it is settled), and
 * each block's height at the drawn width is cached, so drawing a long
 * document only lays out the blocks that show, and follow[] is cheap.
 *
 *   mut md  = markdown::markdown_new[4096];
 *   expr m  = addr[md];
 *   m.set_streaming[true];
 *   m.append["# Title\n\nSome **bo"];
 *   m.draw[b, 0, 0, 80, 24];
 *   m.append["ld** text\n"]; m.finish[];
 */
mode[functional];
use[max, min from std::core::order];
use[term::screen];
use[term::text];
use[term::highlight];
use[term::texttable];
use[Block, alloc, byte_at, grow, next_cap, put, put_byte, text_at, word from term::heapbuf];

// block kinds (a quote is not a block: blocks inside quotes have quote depth > 0)
const B_PARA: i64    = 1;
const B_HEADING: i64 = 2;
const B_CODE: i64    = 3;
const B_ITEM: i64    = 5;
const B_RULE: i64    = 6;
const B_TABLE: i64   = 7;

private const K_KIND: i64   = 0;
private const K_START: i64  = 1;  // first line
private const K_END: i64    = 2;  // past the last line (its newline included)
private const K_LEVEL: i64  = 3;  // heading level, list depth
private const K_AUX: i64    = 4;  // item: 0 bullet, else number + 1; code: info start; table: columns
private const K_AUX2: i64   = 5;  // item: task 0 none / 1 open / 2 done; code: info end; table: delimiter row
private const K_BODY: i64   = 6;  // where the first line's content starts (after a marker)
private const K_QUOTE: i64  = 7;  // quote depth
private const K_INDENT: i64 = 8;  // cells of list indentation it is drawn with
private const K_STRIP: i64  = 9;  // code: source columns of container indentation each line drops
private const K_MARKW: i64  = 10; // item: the marker's width in cells
private const K_ROWS: i64   = 11; // rows at the cached width (-1: unknown)
private const K_GAP: i64    = 12; // blank lines in the source before it
private const K_FROM: i64   = 13; // the line it begins on (a fence's own line for code)
private const K_QIN: i64    = 14; // quote depth inside its list items (drawn after the indent)
private const K_WORDS: i64  = 15;

// open list items while parsing: (content column, child indent, quote depth)
private const STACK_MAX: i64 = 64;

// a display byte's style: attrs | group << 8 | link << 16
private const S_GROUP: i64 = 256;
private const S_LINK: i64  = 65536;

store Markdown {
    mut src:       Block;
    mut len:       i64;
    mut cap:       i64;
    mut streaming: bool;
    mut conceal:   bool;
    mut theme:     highlight::Theme;
    mut fore:      i64;
    mut back:      i64;
    mut code_bg:   i64;
    mut quote_fg:  i64;
    mut rule_fg:   i64;
    mut bullet_fg: i64;
    mut blocks:    Block;
    mut n_blocks:  i64;
    mut block_cap: i64;
    mut dirty_at:  i64; // the first byte changed since the last parse (len: none)
    mut parsed:    bool;
    mut parses:    i64; // blocks parsed so far (to observe incremental work)
    mut cache_w:   i64;
    mut stack:     Block;
    mut depth:     i64;
    mut join:      Block; // a block's content with prefixes stripped
    mut join_len:  i64;
    mut join_cap:  i64;
    mut disp:      Block; // what shows, after inline parsing
    mut dstyle:    Block; // a style word per display byte
    mut disp_len:  i64;
    mut disp_cap:  i64;
    mut spans:     highlight::Spans;
    mut table:     texttable::TextTable;
    mut top:       i64;  // rows scrolled
    mut dry:       bool; // measuring: no drawing
    mut open_tail: bool; // inline spans may run to the end (streaming, last block)
    mut cur_qin:   i64;  // parsing: the line's quote depth inside its list items

    op text[self: noescape ptr[Markdown]] return[str] { return text_at[self.src, self.len]; }

    op set_text[self: noescape ptr[Markdown], s: str] {
        set self.len      = 0;
        set self.top      = 0;
        set self.n_blocks = 0;
        set self.dirty_at = 0;
        self.append[s];
    }

    op append[self: noescape ptr[Markdown], s: str] {
        expr n = s.len as i64;
        if[self.len + n > self.cap] {
            expr nc      = next_cap[self.cap, self.len + n];
            set self.src = grow[self.src, self.len, nc];
            set self.cap = nc;
        };
        mut i: i64 = 0;
        limit[i < n][i += 1] { put_byte[self.src, self.len + i, s[i] as i64]; };
        set self.dirty_at = min[self.dirty_at, self.len];
        set self.len += n;
        set self.parsed = false;
    }

    op set_streaming[self: noescape ptr[Markdown], on: bool] {
        set self.streaming = on;
        // what waited at the end may now be decided: re-parse the tail
        set self.dirty_at = min[self.dirty_at, max[self.len - 1, 0]];
        set self.parsed   = false;
    }
    // the stream is complete
    op finish[self: noescape ptr[Markdown]] { self.set_streaming[false]; }
    op set_conceal[self: noescape ptr[Markdown], on: bool] { set self.conceal = on; set self.cache_w = 0 - 1; }
    op set_theme[self: noescape ptr[Markdown], t: highlight::Theme] { set self.theme = t; }
    op set_colors[self: noescape ptr[Markdown], fg: i64, bg: i64, code_bg: i64] {
        set self.fore = fg; set self.back = bg; set self.code_bg = code_bg;
    }

    op block_count[self: noescape ptr[Markdown]] return[i64] { ensure_parsed[self]; return self.n_blocks; }
    op block_kind[self: noescape ptr[Markdown], k: i64] return[i64] { ensure_parsed[self]; return bw[self, k, K_KIND]; }
    op block_level[
        self: noescape ptr[Markdown],
        k: i64,
    ] return[i64] { ensure_parsed[self]; return bw[self, k, K_LEVEL]; }
    // quote depth: outside its list items plus inside them
    op block_quote[self: noescape ptr[Markdown], k: i64] return[i64] {
        ensure_parsed[self];
        return bw[self, k, K_QUOTE] + bw[self, k, K_QIN];
    }
    op block_indent[
        self: noescape ptr[Markdown],
        k: i64,
    ] return[i64] { ensure_parsed[self]; return bw[self, k, K_INDENT]; }
    // blocks parsed since creation: an append re-parses only the tail
    op parse_work[self: noescape ptr[Markdown]] return[i64] { return self.parses; }

    // the rows the document takes at `width` columns
    op height[self: noescape ptr[Markdown], width: i64] return[i64] {
        mut scratch = screen::buffer_new[1, 1];
        return render[self, addr[scratch], 0, 0, width, 0, 0];
    }

    op scroll_to[self: noescape ptr[Markdown], row: i64] { set self.top = max[row, 0]; }
    op scroll_by[self: noescape ptr[Markdown], d: i64] { self.scroll_to[self.top + d]; }
    // keep the end in view for a w x h area (a streaming answer)
    op follow[self: noescape ptr[Markdown], w: i64, h: i64] { self.scroll_to[self.height[w] - h]; }

    // Draw into (x, y, w, h) from row `top`; returns the rows the whole document takes.
    op draw[
        self: noescape ptr[Markdown],
        dst: noescape ptr[screen::buffer],
        x: i64,
        y: i64,
        w: i64,
        h: i64,
    ] return[i64] {
        dst.push_scissor[x, y, w, h];
        if[self.back != screen::TRANSPARENT] { dst.fill_rect[x, y, w, h, self.back]; };
        expr rows = render[self, dst, x, y, w, self.top, h];
        dst.pop_scissor[];
        return rows;
    }
}

// a markdown document with room for `cap` bytes to start with (it grows)
func markdown_new[cap: i64] return[Markdown] {
    mut t   = texttable::table_new[1];
    expr tp = addr[t];
    tp.set_header[true, screen::ATTR_BOLD];
    tp.set_borders[true, true, screen::BORDER_ROUNDED, screen::indexed[240]];
    return Markdown[
        src = alloc[max[cap, 16]],
        len = 0,
        cap = max[cap, 16],
        streaming = false,
        conceal = true,
        theme = highlight::theme_default[],
        fore = screen::default_fg[],
        back = screen::TRANSPARENT,
        code_bg = screen::indexed[235],
        quote_fg = screen::indexed[244],
        rule_fg = screen::indexed[240],
        bullet_fg = screen::indexed[75],
        blocks = alloc[64 * K_WORDS * 8],
        n_blocks = 0,
        block_cap = 64,
        dirty_at = 0,
        parsed = false,
        parses = 0,
        cache_w = 0 - 1,
        stack = alloc[STACK_MAX * 24],
        depth = 0,
        join = alloc[1024],
        join_len = 0,
        join_cap = 1024,
        disp = alloc[1024],
        dstyle = alloc[1024 * 8],
        disp_len = 0,
        disp_cap = 1024,
        spans = highlight::spans_new[256],
        table = t,
        top = 0,
        dry = false,
        open_tail = false,
        cur_qin = 0,
    ];
}

private func bw[m: noescape ptr[Markdown], k: i64, f: i64] return[i64] {
    return word[m.blocks, k * K_WORDS + f];
}

private func bput[m: noescape ptr[Markdown], k: i64, f: i64, v: i64] {
    put[m.blocks, k * K_WORDS + f, v];
}

// ---- line classification -------------------------------------------------------------------------------

private func ch[m: noescape ptr[Markdown], i: i64] return[i64] {
    if[i < 0 || i >= m.len] { return 0 - 1; };
    return byte_at[m.src, i];
}

private func line_stop[m: noescape ptr[Markdown], p: i64, limit_at: i64] return[i64] {
    mut q = p;
    limit[q < limit_at && byte_at[m.src, q] != 10] { set q += 1; };
    return q;
}

private func skip_spaces[m: noescape ptr[Markdown], p: i64, e: i64] return[i64] {
    mut q = p;
    limit[q < e && (byte_at[m.src, q] == 32 || byte_at[m.src, q] == 9)] { set q += 1; };
    return q;
}

private func is_blank[m: noescape ptr[Markdown], p: i64, e: i64] return[bool] {
    return skip_spaces[m, p, e] >= e;
}

// the fence run length at p (``` or ~~~, at most 3 spaces in), 0 if none
private func fence_at[m: noescape ptr[Markdown], p: i64, e: i64] return[i64] {
    expr q = skip_spaces[m, p, e];
    if[q - p > 3] { return 0; };
    expr c = ch[m, q];
    if[c != 96 && c != 126] { return 0; };
    mut r = q;
    limit[r < e && byte_at[m.src, r] == c] { set r += 1; };
    if[r - q < 3] { return 0; };
    return r - q;
}

private func atx_level[m: noescape ptr[Markdown], p: i64, e: i64] return[i64] {
    expr q = skip_spaces[m, p, e];
    if[q - p > 3] { return 0; };
    mut r = q;
    limit[r < e && byte_at[m.src, r] == 35] { set r += 1; };
    expr n = r - q;
    if[n < 1 || n > 6] { return 0; };
    if[r < e && byte_at[m.src, r] != 32 && byte_at[m.src, r] != 9] { return 0; };
    return n;
}

private func is_rule[m: noescape ptr[Markdown], p: i64, e: i64] return[bool] {
    expr q = skip_spaces[m, p, e];
    if[q - p > 3 || q >= e] { return false; };
    expr c = byte_at[m.src, q];
    if[c != 45 && c != 42 && c != 95] { return false; };
    mut n: i64 = 0;
    mut r      = q;
    limit[r < e][r += 1] {
        expr d = byte_at[m.src, r];
        if[d == c] { set n += 1; } elif[d != 32 && d != 9] { return false; };
    };
    return n >= 3;
}

// 1 for a === underline, 2 for ---, 0 otherwise
private func setext_level[m: noescape ptr[Markdown], p: i64, e: i64] return[i64] {
    expr q = skip_spaces[m, p, e];
    if[q - p > 3 || q >= e] { return 0; };
    expr c = byte_at[m.src, q];
    if[c != 61 && c != 45] { return 0; };
    mut r = q;
    limit[r < e && byte_at[m.src, r] == c] { set r += 1; };
    if[skip_spaces[m, r, e] < e] { return 0; };
    if[c == 61] { return 1; };
    return 2;
}

private func is_quote[m: noescape ptr[Markdown], p: i64, e: i64] return[bool] {
    expr q = skip_spaces[m, p, e];
    return q - p <= 3 && ch[m, q] == 62 && q < e;
}

/*
 * A list marker at p: returns where the item's content starts (0 if none)
 * and writes the number + 1 (0: bullet) and the indentation.
 */
private func list_marker[
    m: noescape ptr[Markdown],
    p: i64,
    e: i64,
    num: noescape ptr[i64],
    indent: noescape ptr[i64],
] return[i64] {
    expr q            = skip_spaces[m, p, e];
    set deref[indent] = q - p;
    if[q >= e] { return 0; };
    expr c = byte_at[m.src, q];
    mut r  = q;
    if[c == 45 || c == 42 || c == 43] {
        set r          = q + 1;
        set deref[num] = 0;
    } else {
        mut v: i64 = 0;
        limit[r < e && r - q < 9 && byte_at[m.src, r] >= 48 && byte_at[m.src, r] <= 57] {
            set v = v * 10 + byte_at[m.src, r] - 48;
            set r += 1;
        };
        if[r == q || r >= e || (byte_at[m.src, r] != 46 && byte_at[m.src, r] != 41)] { return 0; };
        set r += 1;
        set deref[num] = v + 1;
    };
    if[r < e && byte_at[m.src, r] != 32 && byte_at[m.src, r] != 9] { return 0; };
    return skip_spaces[m, r, e];
}

private func has_pipe[m: noescape ptr[Markdown], p: i64, e: i64] return[bool] {
    mut q = p;
    limit[q < e][q += 1] {
        if[byte_at[m.src, q] == 92] { set q += 1; continue; };
        if[byte_at[m.src, q] == 124] { return true; };
    };
    return false;
}

// a table delimiter row: | :--- | ---: | :-: |
private func is_delim_row[m: noescape ptr[Markdown], p: i64, e: i64] return[bool] {
    mut dashes = false;
    mut q      = p;
    limit[q < e][q += 1] {
        expr c = byte_at[m.src, q];
        if[c == 45] { set dashes = true; continue; };
        if[c != 124 && c != 58 && c != 32 && c != 9] { return false; };
    };
    return dashes && has_pipe[m, p, e];
}

// ---- containers ----------------------------------------------------------------------------------------

// skip up to `max_q` quote markers ("> ") from p; writes how many were found
private func strip_quotes[m: noescape ptr[Markdown], p: i64, e: i64, max_q: i64, found: noescape ptr[i64]] return[i64] {
    mut q      = p;
    mut d: i64 = 0;
    limit[d < max_q] {
        expr s = skip_spaces[m, q, e];
        if[s - q > 3 || s >= e || byte_at[m.src, s] != 62] { break; };
        set q = s + 1;
        if[q < e && byte_at[m.src, q] == 32] { set q += 1; };
        set d += 1;
    };
    set deref[found] = d;
    return q;
}

// columns of leading whitespace at p (a tab advances to the next multiple of 4)
private func indent_cols[m: noescape ptr[Markdown], p: i64, e: i64] return[i64] {
    mut c: i64 = 0;
    mut q      = p;
    limit[q < e] {
        expr b = byte_at[m.src, q];
        if[b == 32] { set c += 1; } elif[b == 9] { set c = (c / 4 + 1) * 4; } else { break; };
        set q += 1;
    };
    return c;
}

// p advanced past up to `cols` columns of whitespace
private func skip_cols[m: noescape ptr[Markdown], p: i64, e: i64, cols: i64] return[i64] {
    mut c: i64 = 0;
    mut q      = p;
    limit[q < e && c < cols] {
        expr b = byte_at[m.src, q];
        if[b == 32] { set c += 1; } elif[b == 9] { set c = (c / 4 + 1) * 4; } else { break; };
        set q += 1;
    };
    return q;
}

private func top_col[m: noescape ptr[Markdown]] return[i64] {
    if[m.depth == 0] { return 0; };
    return word[m.stack, (m.depth - 1) * 3];
}

private func top_child[m: noescape ptr[Markdown]] return[i64] {
    if[m.depth == 0] { return 0; };
    return word[m.stack, (m.depth - 1) * 3 + 1];
}

private func top_quote[m: noescape ptr[Markdown]] return[i64] {
    if[m.depth == 0] { return 0 - 1; };
    return word[m.stack, (m.depth - 1) * 3 + 2];
}

private func push_item[m: noescape ptr[Markdown], col: i64, child: i64, quote: i64] {
    if[m.depth >= STACK_MAX] { return; };
    put[m.stack, m.depth * 3, col];
    put[m.stack, m.depth * 3 + 1, child];
    put[m.stack, m.depth * 3 + 2, quote];
    set m.depth += 1;
}

// ---- block parsing -------------------------------------------------------------------------------------

private func add_block[
    m: noescape ptr[Markdown],
    kind: i64,
    from: i64,
    start: i64,
    end: i64,
    body: i64,
    quote: i64,
    gap: i64,
] return[i64] {
    expr k0 = add_block0[m, kind, from, start, end, body, quote, gap];
    bput[m, k0, K_STRIP, top_col[m]];
    bput[m, k0, K_QIN, m.cur_qin];
    return k0;
}

private func add_block0[
    m: noescape ptr[Markdown],
    kind: i64,
    from: i64,
    start: i64,
    end: i64,
    body: i64,
    quote: i64,
    gap: i64,
] return[i64] {
    if[m.n_blocks >= m.block_cap] {
        expr bc         = next_cap[m.block_cap, m.n_blocks + 1];
        set m.blocks    = grow[m.blocks, m.block_cap * K_WORDS * 8, bc * K_WORDS * 8];
        set m.block_cap = bc;
    };
    expr k     = m.n_blocks;
    mut f: i64 = 0;
    limit[f < K_WORDS][f += 1] { bput[m, k, f, 0]; };
    bput[m, k, K_KIND, kind];
    bput[m, k, K_FROM, from];
    bput[m, k, K_START, start];
    bput[m, k, K_END, end];
    bput[m, k, K_BODY, body];
    bput[m, k, K_QUOTE, quote];
    bput[m, k, K_INDENT, top_child[m]];
    bput[m, k, K_ROWS, 0 - 1];
    bput[m, k, K_GAP, gap];
    set m.n_blocks += 1;
    set m.parses += 1;
    return k;
}

private func last_kind[m: noescape ptr[Markdown]] return[i64] {
    if[m.n_blocks == 0] { return 0; };
    return bw[m, m.n_blocks - 1, K_KIND];
}

// does the content at p start a block other than a paragraph continuation
private func starts_block[m: noescape ptr[Markdown], p: i64, e: i64] return[bool] {
    mut num: i64 = 0;
    mut ind: i64 = 0;
    return fence_at[m, p, e] > 0 || atx_level[m, p, e] > 0 || is_rule[m, p, e] || is_quote[m, p, e]
        || list_marker[m, p, e, addr[num], addr[ind]] > 0;
}

/*
 * Where parsing resumes: the last top-level block after a blank line that
 * starts before the first changed byte (everything before it is settled),
 * else the start. Writes the blank lines before it.
 */
private func restart_point[m: noescape ptr[Markdown], gap: noescape ptr[i64]] return[i64] {
    mut k = m.n_blocks - 1;
    limit[k > 0][k -= 1] {
        if[bw[m, k, K_QUOTE] == 0 && bw[m, k, K_INDENT] == 0 && bw[m, k, K_GAP] > 0 && bw[m, k, K_FROM] <= m.dirty_at] {
            set deref[gap] = bw[m, k, K_GAP];
            return k;
        };
    };
    set deref[gap] = 0;
    return 0;
}

private func ensure_parsed[m: noescape ptr[Markdown]] {
    if[m.parsed] { return; };
    mut gap: i64 = 0;
    expr ks      = restart_point[m, addr[gap]];
    mut p: i64   = 0;
    if[ks > 0] { set p = bw[m, ks, K_FROM]; };
    set m.n_blocks = ks;
    set m.depth    = 0;
    // while streaming, an unfinished last line that could still change what it is waits
    mut end = m.len;
    if[m.streaming && m.len > 0 && byte_at[m.src, m.len - 1] != 10] {
        mut ls = m.len;
        limit[ls > 0 && byte_at[m.src, ls - 1] != 10] { set ls -= 1; };
        mut qd: i64 = 0;
        expr c0     = strip_quotes[m, ls, m.len, 64, addr[qd]];
        expr q      = skip_spaces[m, c0, m.len];
        expr c      = ch[m, q];
        if[c == 124 || c == 96 || c == 126 || setext_level[m, c0, m.len] > 0 || q >= m.len] { set end = ls; };
    };
    parse_lines[m, p, end, gap];
    set m.dirty_at = m.len;
    set m.parsed   = true;
}

private func parse_lines[m: noescape ptr[Markdown], from: i64, end: i64, gap0: i64] {
    mut p         = from;
    mut para_open = false; // the last block takes lazy continuation lines
    mut blanks    = gap0;
    limit[p < end] {
        expr e      = line_stop[m, p, end];
        expr next   = min[e + 1, end];
        mut qd: i64 = 0;
        expr c0     = strip_quotes[m, p, e, 64, addr[qd]];
        if[is_blank[m, c0, e]] {
            set para_open = false;
            set blanks += 1;
            set p = next;
            continue;
        };
        expr ind = indent_cols[m, c0, e];
        expr lk  = last_kind[m];
        // a setext underline below a paragraph in the same container
        if[para_open && lk == B_PARA && bw[m, m.n_blocks - 1, K_QUOTE] == qd && ind >= top_col[m]] {
            expr sl = setext_level[m, skip_cols[m, c0, e, top_col[m]], e];
            if[sl > 0] {
                expr k = m.n_blocks - 1;
                bput[m, k, K_KIND, B_HEADING];
                bput[m, k, K_LEVEL, sl];
                bput[m, k, K_AUX, 1];
                bput[m, k, K_END, next];
                set para_open = false;
                set p         = next;
                continue;
            };
        };
        // lazy continuation: more text for the open paragraph, whatever its containers
        if[para_open && (lk == B_PARA || lk == B_ITEM) && qd <= bw[m, m.n_blocks - 1, K_QUOTE]
            && !starts_block[m, skip_spaces[m, c0, e], e] && !(has_pipe[m, c0, e] && next < end && is_delim_row[m, next, line_stop[m, next, end]])] {
            bput[m, m.n_blocks - 1, K_END, next];
            set p = next;
            continue;
        };
        // leave the list items this line is not inside
        limit[m.depth > 0 && (top_quote[m] != qd || ind < top_col[m])] { set m.depth -= 1; };
        expr ccol     = top_col[m];
        mut qin: i64  = 0;
        expr c        = strip_quotes[m, skip_cols[m, c0, e, ccol], e, 64, addr[qin]];
        expr was_open = para_open;
        set m.cur_qin = qin;
        set para_open = false;
        // a quoted paragraph inside a list item goes on
        if[was_open && lk == B_PARA && qin > 0 && bw[m, m.n_blocks - 1, K_QUOTE] == qd && bw[m, m.n_blocks - 1, K_QIN] == qin
            && bw[m, m.n_blocks - 1, K_INDENT] == top_child[m] && !starts_block[m, skip_spaces[m, c, e], e]] {
            bput[m, m.n_blocks - 1, K_END, next];
            set para_open = true;
            set p         = next;
            continue;
        };
        // fenced code: to the closing fence, the end of its container, or the end
        expr fl = fence_at[m, c, e];
        if[fl > 0] {
            expr q    = skip_spaces[m, c, e];
            expr fc   = byte_at[m.src, q];
            expr info = skip_spaces[m, q + fl, e];
            mut r     = next;
            mut close = end;
            mut after = end;
            limit[r < end] {
                expr re     = line_stop[m, r, end];
                mut rq: i64 = 0;
                expr rc0    = strip_quotes[m, r, re, qd, addr[rq]];
                expr blank  = is_blank[m, rc0, re];
                if[rq < qd || (!blank && indent_cols[m, rc0, re] < ccol)] { set close = r; set after = r; break; };
                mut ri: i64 = 0;
                expr rc     = strip_quotes[m, skip_cols[m, rc0, re, ccol], re, qin, addr[ri]];
                if[ri < qin && !blank] { set close = r; set after = r; break; };
                expr rf = fence_at[m, rc, re];
                if[rf >= fl && byte_at[m.src, skip_spaces[m, rc, re]] == fc && skip_spaces[m, skip_spaces[m, rc, re] + rf, re] >= re] {
                    set close = r;
                    set after = min[re + 1, end];
                    break;
                };
                set r = min[re + 1, end];
            };
            expr k = add_block[m, B_CODE, p, next, close, next, qd, blanks];
            bput[m, k, K_AUX, info];
            bput[m, k, K_AUX2, e];
            set blanks = 0;
            set p      = after;
            continue;
        };
        expr lvl = atx_level[m, c, e];
        if[lvl > 0] {
            expr k = add_block[m, B_HEADING, p, p, next, skip_spaces[m, skip_spaces[m, c, e] + lvl, e], qd, blanks];
            bput[m, k, K_LEVEL, lvl];
            set blanks = 0;
            set p      = next;
            continue;
        };
        if[is_rule[m, c, e]] {
            add_block[m, B_RULE, p, p, next, c, qd, blanks];
            set blanks = 0;
            set p      = next;
            continue;
        };
        mut num: i64 = 0;
        mut mi: i64  = 0;
        expr body    = list_marker[m, c, e, addr[num], addr[mi]];
        if[body > 0] {
            mut task: i64 = 0;
            mut content   = body;
            if[body + 3 <= e && byte_at[m.src, body] == 91 && byte_at[m.src, body + 2] == 93
                && (body + 3 == e || byte_at[m.src, body + 3] == 32)] {
                expr mark = byte_at[m.src, body + 1];
                if[mark == 32] { set task = 1; } elif[mark == 120 || mark == 88] { set task = 2; };
                if[task > 0] { set content = skip_spaces[m, body + 3, e]; };
            };
            mut mw: i64 = 2;
            if[num > 0 && task == 0] {
                mut nd: i64 = 1;
                mut v       = num - 1;
                limit[v >= 10] { set v = v / 10; set nd += 1; };
                set mw = nd + 2;
            };
            expr k = add_block[m, B_ITEM, p, p, next, content, qd, blanks];
            bput[m, k, K_LEVEL, m.depth];
            bput[m, k, K_AUX, num];
            bput[m, k, K_AUX2, task];
            bput[m, k, K_MARKW, mw];
            // lines indented to the item's text belong to it
            mut col = ccol + (body - c);
            if[body >= e] { set col = ccol + (body - c) + 1; };
            push_item[m, col, top_child[m] + mw, qd];
            set blanks    = 0;
            set para_open = true;
            set p         = next;
            continue;
        };
        // a table: a row with pipes followed by a delimiter row
        if[has_pipe[m, c, e] && next < end] {
            expr de     = line_stop[m, next, end];
            mut dq: i64 = 0;
            expr dc     = strip_quotes[m, next, de, qd, addr[dq]];
            if[dq == qd && is_delim_row[m, dc, de]] {
                mut cols: i64 = 0;
                mut q         = dc;
                limit[q < de][q += 1] {
                    if[byte_at[m.src, q] == 45 && (q == dc || byte_at[m.src, q - 1] != 45)] { set cols += 1; };
                };
                mut r = min[de + 1, end];
                limit[r < end] {
                    expr re     = line_stop[m, r, end];
                    mut rq: i64 = 0;
                    expr rc     = strip_quotes[m, r, re, qd, addr[rq]];
                    if[rq != qd || is_blank[m, rc, re] || !has_pipe[m, rc, re]] { break; };
                    set r = min[re + 1, end];
                };
                expr k = add_block[m, B_TABLE, p, p, r, c, qd, blanks];
                bput[m, k, K_AUX, max[cols, 1]];
                bput[m, k, K_AUX2, next];
                set blanks = 0;
                set p      = r;
                continue;
            };
        };
        add_block[m, B_PARA, p, p, next, skip_spaces[m, c, e], qd, blanks];
        set blanks    = 0;
        set para_open = true;
        set p         = next;
    };
}

// ---- inline parsing ------------------------------------------------------------------------------------

private func jb[m: noescape ptr[Markdown], i: i64] return[i64] {
    if[i < 0 || i >= m.join_len] { return 0 - 1; };
    return byte_at[m.join, i];
}

private func join_byte[m: noescape ptr[Markdown], c: i64] {
    if[m.join_len >= m.join_cap] {
        expr jc        = next_cap[m.join_cap, m.join_len + 1];
        set m.join     = grow[m.join, m.join_len, jc];
        set m.join_cap = jc;
    };
    put_byte[m.join, m.join_len, c];
    set m.join_len += 1;
}

private func emit[m: noescape ptr[Markdown], c: i64, style: i64] {
    if[m.disp_len >= m.disp_cap] {
        expr dc        = next_cap[m.disp_cap, m.disp_len + 1];
        set m.disp     = grow[m.disp, m.disp_len, dc];
        set m.dstyle   = grow[m.dstyle, m.disp_len * 8, dc * 8];
        set m.disp_cap = dc;
    };
    put_byte[m.disp, m.disp_len, c];
    put[m.dstyle, m.disp_len, style];
    set m.disp_len += 1;
}

private func marker[m: noescape ptr[Markdown], a: i64, n: i64] {
    if[m.conceal] { return; };
    mut i: i64 = 0;
    limit[i < n][i += 1] { emit[m, jb[m, a + i], (highlight::G_PUNCT * S_GROUP) | screen::ATTR_DIM]; };
}

private func is_punct[c: i64] return[bool] {
    return (c >= 33 && c <= 47) || (c >= 58 && c <= 64) || (c >= 91 && c <= 96) || (c >= 123 && c <= 126);
}

private func is_alnum[c: i64] return[bool] {
    return (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
}

// the next run of `n` copies of c at or after `from` before `b` that can close (not after a space), -1 if none
private func find_closer[m: noescape ptr[Markdown], from: i64, b: i64, c: i64, n: i64] return[i64] {
    mut i = from;
    limit[i + n <= b] {
        if[jb[m, i] == 92] { set i += 2; continue; };
        if[jb[m, i] == 96 && c != 96] {
            // skip code spans
            mut k = i;
            limit[k < b && jb[m, k] == 96] { set k += 1; };
            expr run = k - i;
            mut j    = k;
            limit[j < b] {
                if[jb[m, j] == 96] {
                    mut r = j;
                    limit[r < b && jb[m, r] == 96] { set r += 1; };
                    if[r - j == run] { break; };
                    set j = r;
                    continue;
                };
                set j += 1;
            };
            set i = j + run;
            continue;
        };
        mut ok     = true;
        mut k: i64 = 0;
        limit[k < n][k += 1] { if[jb[m, i + k] != c] { set ok = false; break; }; };
        if[ok && jb[m, i + n] != c && jb[m, i - 1] != 32] {
            if[n == 1 && jb[m, i - 1] == c] { set i += 1; continue; };
            return i;
        };
        if[ok] { set i += n; } else { set i += 1; };
    };
    return 0 - 1;
}

private func inline_range[m: noescape ptr[Markdown], a: i64, b: i64, base: i64, tail: bool] {
    mut i = a;
    limit[i < b] {
        expr c = jb[m, i];
        // escapes and hard breaks
        if[c == 92 && i + 1 < b && is_punct[jb[m, i + 1]]] {
            marker[m, i, 1];
            emit[m, jb[m, i + 1], base];
            set i += 2;
            continue;
        };
        if[c == 10] { emit[m, 10, base]; set i += 1; continue; };
        // code spans
        if[c == 96] {
            mut k = i;
            limit[k < b && jb[m, k] == 96] { set k += 1; };
            expr run  = k - i;
            mut j     = k;
            mut close = 0 - 1;
            limit[j < b] {
                if[jb[m, j] == 96] {
                    mut r = j;
                    limit[r < b && jb[m, r] == 96] { set r += 1; };
                    if[r - j == run] { set close = j; break; };
                    set j = r;
                    continue;
                };
                set j += 1;
            };
            if[close < 0 && tail] { set close = b; };
            if[close >= 0] {
                marker[m, i, run];
                expr cs = (base & (0 - S_LINK)) | (highlight::G_CODE * S_GROUP) | (base & 255);
                mut q   = k;
                limit[q < close][q += 1] { emit[m, jb[m, q], cs]; };
                marker[m, close, min[run, b - close]];
                set i = min[close + run, b];
                continue;
            };
            mut q = i;
            limit[q < k][q += 1] { emit[m, 96, base]; };
            set i = k;
            continue;
        };
        // strong / emphasis / strike
        if[c == 42 || c == 95 || c == 126] {
            mut n: i64 = 1;
            if[jb[m, i + 1] == c] { set n = 2; };
            expr opens = jb[m, i + n] != 32 && jb[m, i + n] >= 0 && !(c == 95 && is_alnum[jb[m, i - 1]]);
            if[c == 126 && n == 1] {
                emit[m, c, base]; set i += 1; continue;
            };
            if[opens] {
                mut close = find_closer[m, i + n + 1, b, c, n];
                if[close < 0 && n == 1] { set close = find_closer[m, i + 2, b, c, n]; };
                if[close < 0 && tail] { set close = b; };
                if[close > i + n - 1] {
                    mut add = screen::ATTR_ITALIC;
                    if[n == 2] { set add = screen::ATTR_BOLD; };
                    if[c == 126] { set add = screen::ATTR_STRIKE; };
                    marker[m, i, n];
                    inline_range[m, i + n, close, base | add, tail];
                    if[close < b] { marker[m, close, n]; };
                    set i = min[close + n, b];
                    continue;
                };
            };
            mut q: i64 = 0;
            limit[q < n][q += 1] { emit[m, c, base]; };
            set i += n;
            continue;
        };
        // links: [text](url) and <scheme:...>
        if[c == 91] {
            mut depth: i64 = 0;
            mut j          = i;
            mut rb         = 0 - 1;
            limit[j < b][j += 1] {
                if[jb[m, j] == 92] { set j += 1; continue; };
                if[jb[m, j] == 91] { set depth += 1; };
                if[jb[m, j] == 93] { set depth -= 1; if[depth == 0] { set rb = j; break; }; };
            };
            if[rb > 0 && jb[m, rb + 1] == 40] {
                mut rp = rb + 2;
                limit[rp < b && jb[m, rp] != 41 && jb[m, rp] != 32] { set rp += 1; };
                if[rp < b && jb[m, rp] == 41] {
                    expr id = link_id[m, rb + 2, rp];
                    expr ls = (base & 255) | screen::ATTR_UNDERLINE | (highlight::G_LINK * S_GROUP) | (id * S_LINK);
                    marker[m, i, 1];
                    inline_range[m, i + 1, rb, ls, false];
                    marker[m, rb, rp + 1 - rb];
                    set i = rp + 1;
                    continue;
                };
            };
        };
        if[c == 60] {
            mut j = i + 1;
            limit[j < b && jb[m, j] != 62 && jb[m, j] != 32 && jb[m, j] != 60] { set j += 1; };
            if[j < b && jb[m, j] == 62 && j - i > 3 && has_scheme[m, i + 1, j]] {
                expr id = link_id[m, i + 1, j];
                marker[m, i, 1];
                mut q = i + 1;
                limit[q < j][q += 1] {
                    emit[m, jb[m, q], screen::ATTR_UNDERLINE | (highlight::G_LINK * S_GROUP) | (id * S_LINK)];
                };
                marker[m, j, 1];
                set i = j + 1;
                continue;
            };
        };
        emit[m, c, base];
        set i += 1;
    };
}

private func has_scheme[m: noescape ptr[Markdown], a: i64, b: i64] return[bool] {
    mut i = a;
    limit[i < b && is_alnum[jb[m, i]]] { set i += 1; };
    return i > a && (jb[m, i] == 58 || jb[m, i] == 64);
}

private func link_id[m: noescape ptr[Markdown], a: i64, b: i64] return[i64] {
    if[b <= a] { return 0; };
    return screen::link[text_at[m.join.from[a], b - a]];
}

/*
 * The content of block k, container prefixes stripped, lines joined (soft
 * breaks become spaces; two trailing spaces or a backslash make a hard
 * break), into join.
 */
private func gather[m: noescape ptr[Markdown], k: i64] {
    expr kind      = bw[m, k, K_KIND];
    expr start     = bw[m, k, K_START];
    expr end       = bw[m, k, K_END];
    expr setext    = kind == B_HEADING && bw[m, k, K_AUX] == 1;
    set m.join_len = 0;
    mut p          = start;
    mut first      = true;
    limit[p < end] {
        expr e      = line_stop[m, p, end];
        mut qd: i64 = 0;
        mut q       = skip_spaces[m, strip_quotes[m, p, e, 64, addr[qd]], e];
        set q       = skip_spaces[m, strip_quotes[m, q, e, 64, addr[qd]], e];
        if[first] { set q = bw[m, k, K_BODY]; };
        // the underline of a setext heading is not text
        if[setext && !first && setext_level[m, q, e] > 0] { break; };
        mut stop = e;
        if[kind == B_HEADING && !setext] {
            // closing #s of an ATX heading
            limit[stop > q && (byte_at[m.src, stop - 1] == 32 || byte_at[m.src, stop - 1] == 35)] { set stop -= 1; };
        };
        mut hard = false;
        if[stop - q >= 2 && byte_at[m.src, stop - 1] == 32 && byte_at[m.src, stop - 2] == 32] { set hard = true; };
        if[stop > q && byte_at[m.src, stop - 1] == 92 && p != start] { set hard = true; set stop -= 1; };
        limit[stop > q && (byte_at[m.src, stop - 1] == 32 || byte_at[m.src, stop - 1] == 9)] { set stop -= 1; };
        if[!first && m.join_len > 0 && jb[m, m.join_len - 1] != 10] { join_byte[m, 32]; };
        mut i = q;
        limit[i < stop][i += 1] { join_byte[m, byte_at[m.src, i]]; };
        if[hard] { join_byte[m, 10]; };
        set first = false;
        set p     = e + 1;
    };
    limit[m.join_len > 0 && jb[m, m.join_len - 1] == 10] { set m.join_len -= 1; };
}

// where line [p, e) of block k's content starts: its quotes, list indentation and inner quotes dropped
private func line_content[m: noescape ptr[Markdown], k: i64, p: i64, e: i64] return[i64] {
    mut found: i64 = 0;
    expr a         = strip_quotes[m, p, e, bw[m, k, K_QUOTE], addr[found]];
    return strip_quotes[m, skip_cols[m, a, e, bw[m, k, K_STRIP]], e, bw[m, k, K_QIN], addr[found]];
}

// a code block's lines, quote markers and container indentation dropped, into join
private func gather_code[m: noescape ptr[Markdown], k: i64] {
    expr start     = bw[m, k, K_START];
    expr end       = bw[m, k, K_END];
    set m.join_len = 0;
    mut p          = start;
    limit[p < end] {
        expr e = line_stop[m, p, end];
        expr c = line_content[m, k, p, e];
        if[p > start] { join_byte[m, 10]; };
        mut i = c;
        limit[i < e][i += 1] {
            expr b = byte_at[m.src, i];
            if[b == 9] {
                join_byte[m, 32]; join_byte[m, 32]; join_byte[m, 32]; join_byte[m, 32];
            } else {
                join_byte[m, b];
            };
        };
        set p = e + 1;
    };
}

private func inline_block[m: noescape ptr[Markdown], k: i64, base: i64] {
    gather[m, k];
    set m.disp_len = 0;
    inline_range[m, 0, m.join_len, base, m.open_tail];
}

// ---- drawing -------------------------------------------------------------------------------------------

/*
 * The display buffer from row `row` at column x, `w` wide (continuation
 * rows also start at x); returns rows used. `bar` > 0 draws that many
 * quote bars left of each row at bar_x.
 */
private func draw_disp[
    m: noescape ptr[Markdown],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    wrap_mode: i64,
    fill_bg: i64,
] return[i64] {
    expr s        = text_at[m.disp, m.disp_len];
    mut rows: i64 = 0;
    mut p: i64    = 0;
    limit[p <= m.disp_len] {
        expr stop = text::line_end[s, p];
        mut q     = p;
        limit {
            expr e = text::break_line[s, q, stop, w, wrap_mode];
            if[!m.dry] {
                if[fill_bg != screen::TRANSPARENT] { dst.fill_rect[x, y + rows, w, 1, fill_bg]; };
                mut col: i64 = 0;
                mut r        = q;
                limit[r < e] {
                    expr ce  = text::cluster_end[s, r];
                    expr cw  = text::cluster_width[s, r, ce];
                    expr st  = word[m.dstyle, r];
                    expr g   = (st / S_GROUP) & 255;
                    mut fg   = m.fore;
                    mut attr = st & 255;
                    if[g != highlight::G_NONE] {
                        set fg   = m.theme.fg_of[g];
                        set attr = attr | m.theme.attr_of[g];
                    };
                    expr id = st / S_LINK;
                    if[id > 0] { set attr = screen::with_link[attr, id]; };
                    mut bg = fill_bg;
                    if[bg == screen::TRANSPARENT] { set bg = m.back; };
                    if[cw > 0 && col + cw <= w] {
                        dst.draw_text[x + col, y + rows, s[(r as u64) until (ce as u64)], fg, bg, attr];
                    };
                    set col += cw;
                    set r = ce;
                };
            };
            set rows += 1;
            expr nq = text::next_line_start[s, e, stop, wrap_mode];
            if[nq >= stop || nq <= q] { break; };
            set q = nq;
        };
        set p = stop + 1;
    };
    return rows;
}

private func put_text[
    m: noescape ptr[Markdown],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    s: str,
    fg: i64,
    attr: i64,
] {
    if[!m.dry] { dst.draw_text[x, y, s, fg, m.back, attr]; };
}

private func bullet_for[depth: i64] return[str] {
    expr d = depth % 3;
    if[d == 0] { return "•"; };
    if[d == 1] { return "◦"; };
    return "▪";
}

// n in digits at (x, y); returns how many
private func draw_number[
    m: noescape ptr[Markdown],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    n: i64,
] return[i64] {
    mut nd: i64 = 1;
    mut v       = n;
    limit[v >= 10] { set v = v / 10; set nd += 1; };
    if[!m.dry] {
        set v      = n;
        mut i: i64 = nd - 1;
        limit[i >= 0][i -= 1] {
            dst.cell[x + i, y, 48 + v % 10, m.bullet_fg, m.back, 0];
            set v = v / 10;
        };
    };
    return nd;
}

// the blank rows drawn before block k
private func gap_before[m: noescape ptr[Markdown], k: i64] return[i64] {
    if[k == 0] { return 0; };
    if[bw[m, k, K_GAP] > 0] { return 1; };
    expr kind = bw[m, k, K_KIND];
    expr prev = bw[m, k - 1, K_KIND];
    // tight lists: items, and what continues an item, follow without a blank row
    if[kind == B_ITEM && prev == B_ITEM] { return 0; };
    if[bw[m, k, K_INDENT] > 0 && bw[m, k, K_INDENT] >= bw[m, k - 1, K_INDENT]] { return 0; };
    return 1;
}

// quote bars left of `rows` rows at y for depth `qd`
private func bars[m: noescape ptr[Markdown], dst: noescape ptr[screen::buffer], x: i64, y: i64, rows: i64, qd: i64] {
    if[m.dry] { return; };
    mut r: i64 = 0;
    limit[r < rows][r += 1] {
        mut d: i64 = 0;
        limit[d < qd][d += 1] { dst.cell[x + d * 2, y + r, 0x2502, m.quote_fg, m.back, 0]; };
    };
}

/*
 * Lay out the document `w` wide and draw the rows [top, top + h) of it at
 * (x, y) (h = 0: only measure). Block heights are cached per width;
 * blocks outside the window are measured, not drawn. Returns all rows.
 */
private func render[
    m: noescape ptr[Markdown],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    top: i64,
    h: i64,
] return[i64] {
    ensure_parsed[m];
    if[m.cache_w != w] {
        mut k: i64 = 0;
        limit[k < m.n_blocks][k += 1] { bput[m, k, K_ROWS, 0 - 1]; };
        set m.cache_w = w;
    };
    mut row: i64 = 0;
    mut k: i64   = 0;
    limit[k < m.n_blocks][k += 1] {
        expr g = gap_before[m, k];
        if[g > 0 && h > 0 && row >= top && row < top + h] {
            bars[m, dst, x, y + row - top, 1, min[bw[m, k, K_QUOTE], bw[m, k - 1, K_QUOTE]]];
        };
        set row += g;
        set m.open_tail = m.streaming && k == m.n_blocks - 1;
        mut rows        = bw[m, k, K_ROWS];
        if[rows < 0] {
            set m.dry = true;
            set rows  = draw_block[m, dst, x, 0, w, k];
            set m.dry = false;
            if[!m.open_tail] { bput[m, k, K_ROWS, rows]; };
        };
        if[h > 0 && row + rows > top && row < top + h] { draw_block[m, dst, x, y + row - top, w, k]; };
        set row += rows;
    };
    set m.open_tail = false;
    return row;
}

// block k at (x, y) in its containers' bars and indentation; returns its rows
private func draw_block[
    m: noescape ptr[Markdown],
    dst: noescape ptr[screen::buffer],
    x0: i64,
    y: i64,
    w0: i64,
    k: i64,
] return[i64] {
    expr kind = bw[m, k, K_KIND];
    expr lvl  = bw[m, k, K_LEVEL];
    expr qd   = bw[m, k, K_QUOTE];
    expr qi   = bw[m, k, K_QIN];
    expr xi   = x0 + qd * 2 + bw[m, k, K_INDENT];
    expr x    = xi + qi * 2;
    expr w    = max[w0 - qd * 2 - bw[m, k, K_INDENT] - qi * 2, 1];
    mut base  = 0;
    if[qd + qi > 0] { set base = screen::ATTR_ITALIC; };
    mut rows: i64 = 1;
    if[kind == B_HEADING] {
        mut attr = screen::ATTR_BOLD;
        if[lvl == 1] { set attr = attr | screen::ATTR_UNDERLINE; };
        inline_block[m, k, attr | (highlight::G_HEADING * S_GROUP)];
        if[!m.conceal] {
            mut hashes: i64 = 0;
            limit[hashes < lvl][hashes += 1] {
                put_text[m, dst, x + hashes, y, "#", m.theme.fg_of[highlight::G_PUNCT], screen::ATTR_DIM];
            };
            set rows = draw_disp[m, dst, x + lvl + 1, y, max[w - lvl - 1, 1], text::WRAP_WORD, screen::TRANSPARENT];
        } else {
            set rows = draw_disp[m, dst, x, y, w, text::WRAP_WORD, screen::TRANSPARENT];
        };
    } elif[kind == B_PARA] {
        inline_block[m, k, base];
        set rows = draw_disp[m, dst, x, y, w, text::WRAP_WORD, screen::TRANSPARENT];
    } elif[kind == B_RULE] {
        if[!m.dry] {
            mut c: i64 = 0;
            limit[c < w][c += 1] { dst.cell[x + c, y, 0x2500, m.rule_fg, m.back, 0]; };
        };
    } elif[kind == B_ITEM] {
        expr num  = bw[m, k, K_AUX];
        expr task = bw[m, k, K_AUX2];
        expr mw   = bw[m, k, K_MARKW];
        if[task == 2] {
            put_text[m, dst, x, y, "☑", m.bullet_fg, 0];
        } elif[task == 1] {
            put_text[m, dst, x, y, "☐", m.bullet_fg, 0];
        } elif[num > 0] {
            expr nd = draw_number[m, dst, x, y, num - 1];
            put_text[m, dst, x + nd, y, ".", m.bullet_fg, 0];
        } else {
            put_text[m, dst, x, y, bullet_for[lvl], m.bullet_fg, 0];
        };
        mut ibase = base;
        if[task == 2] { set ibase = base | screen::ATTR_STRIKE | screen::ATTR_DIM; };
        inline_block[m, k, ibase];
        set rows = draw_disp[m, dst, x + mw, y, max[w - mw, 1], text::WRAP_WORD, screen::TRANSPARENT];
    } elif[kind == B_CODE] {
        set rows = draw_code[m, dst, x, y, w, k];
    } elif[kind == B_TABLE] {
        set rows = draw_table[m, dst, x, y, w, k];
    };
    bars[m, dst, x0, y, rows, qd];
    bars[m, dst, xi, y, rows, qi];
    return rows;
}

private func draw_code[
    m: noescape ptr[Markdown],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    k: i64,
] return[i64] {
    expr ia = bw[m, k, K_AUX];
    mut ib  = ia;
    limit[ib < bw[m, k, K_AUX2] && byte_at[m.src, ib] != 32 && byte_at[m.src, ib] != 123] { set ib += 1; };
    gather_code[m, k];
    expr body = text_at[m.join, m.join_len];
    mut lang  = highlight::lang_for[text_at[m.src.from[ia], ib - ia]];
    expr sp   = addr[m.spans];
    highlight::lex[addr[lang], body, sp];
    set m.disp_len = 0;
    mut i: i64     = 0;
    limit[i < m.join_len][i += 1] { emit[m, byte_at[m.join, i], sp.at[i] * S_GROUP]; };
    // one column of padding each side, on the code background
    expr rows = draw_disp[m, dst, x + 1, y, max[w - 2, 1], text::WRAP_NONE, m.code_bg];
    if[!m.dry] {
        mut r: i64 = 0;
        limit[r < rows][r += 1] {
            dst.cell[x, y + r, 32, m.fore, m.code_bg, 0];
            dst.cell[x + w - 1, y + r, 32, m.fore, m.code_bg, 0];
        };
    };
    return rows;
}

// split one table row's cells by | and add each (inline-parsed, markers hidden) to the table
private func table_row[m: noescape ptr[Markdown], p: i64, e: i64, cols: i64] {
    expr tp  = addr[m.table];
    mut q    = skip_spaces[m, p, e];
    mut stop = e;
    limit[stop > q && (byte_at[m.src, stop - 1] == 32 || byte_at[m.src, stop - 1] == 9)] { set stop -= 1; };
    if[q < stop && byte_at[m.src, q] == 124] { set q += 1; };
    if[stop > q && byte_at[m.src, stop - 1] == 124 && byte_at[m.src, stop - 2] != 92] { set stop -= 1; };
    mut n: i64    = 0;
    expr conceal  = m.conceal;
    set m.conceal = true;
    limit[n < cols] {
        mut c = q;
        limit[c < stop && byte_at[m.src, c] != 124] {
            if[byte_at[m.src, c] == 92] { set c += 1; };
            set c += 1;
        };
        set c          = min[c, stop];
        set m.join_len = 0;
        mut a          = skip_spaces[m, q, c];
        mut b          = c;
        limit[b > a && byte_at[m.src, b - 1] == 32] { set b -= 1; };
        limit[a < b][a += 1] {
            if[byte_at[m.src, a] == 92 && a + 1 < b && byte_at[m.src, a + 1] == 124] { set a += 1; };
            join_byte[m, byte_at[m.src, a]];
        };
        set m.disp_len = 0;
        inline_range[m, 0, m.join_len, 0, false];
        tp.add[text_at[m.disp, m.disp_len]];
        set n += 1;
        set q = c + 1;
        if[c >= stop] { set q = stop; };
    };
    set m.conceal = conceal;
}

private func draw_table[
    m: noescape ptr[Markdown],
    dst: noescape ptr[screen::buffer],
    x: i64,
    y: i64,
    w: i64,
    k: i64,
] return[i64] {
    expr start = bw[m, k, K_START];
    expr end   = bw[m, k, K_END];
    expr cols  = bw[m, k, K_AUX];
    expr delim = bw[m, k, K_AUX2];
    expr tp    = addr[m.table];
    tp.reset[cols];
    // alignment from the delimiter row
    expr de    = line_stop[m, delim, end];
    mut q      = skip_spaces[m, line_content[m, k, delim, de], de];
    mut c: i64 = 0;
    if[q < de && byte_at[m.src, q] == 124] { set q += 1; };
    limit[c < cols && q < de] {
        mut r = q;
        limit[r < de && byte_at[m.src, r] != 124] { set r += 1; };
        expr a = skip_spaces[m, q, r];
        mut b  = r;
        limit[b > a && byte_at[m.src, b - 1] == 32] { set b -= 1; };
        expr left  = a < b && byte_at[m.src, a] == 58;
        expr right = b > a && byte_at[m.src, b - 1] == 58;
        if[left && right] {
            tp.set_align[c, text::ALIGN_CENTER];
        } elif[right] {
            tp.set_align[c, text::ALIGN_RIGHT];
        };
        set c += 1;
        set q = r + 1;
    };
    mut p = start;
    limit[p < end] {
        expr e = line_stop[m, p, end];
        if[p != delim] {
            table_row[m, line_content[m, k, p, e], e, cols];
        };
        set p = e + 1;
    };
    tp.set_colors[m.fore, m.back];
    if[m.dry] {
        tp.layout[w];
        return tp.height[];
    };
    return tp.draw[dst, x, y, w, 1 << 30];
}
