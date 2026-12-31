/*
 * std/text/fuzzy — subsequence matching with a score, for file pickers and
 * command palettes. A query matches a candidate that holds its characters in
 * order; runs, word starts and matches near the front score higher. A query
 * with no upper-case letter ignores case.
 *
 *   fuzzy::score["fb", "foo/bar.sig"]              // > 0; -1 when no match
 *
 *   mut hits: array[fuzzy::Hit, 100];
 *   expr n = fuzzy::rank[query, names, hits[..]];  // best first
 *
 *   mut at: array[i64, 64];                        // for highlighting
 *   fuzzy::match_positions[query, name, at[..]];
 *
 * Bytes are compared, and only ASCII letters fold case. Queries longer than
 * QUERY_MAX bytes and candidates longer than TEXT_MAX are cut there.
 */

mode[functional];

const QUERY_MAX: i64 = 64;
const TEXT_MAX: i64  = 1024;

const MATCH: i64    = 16;
const RUN: i64      = 12; // the next character also matched
const WORD: i64     = 10; // at the start of a word, or a camelCase hump
const FIRST: i64    = 6;  // at the very start
const EXACT: i64    = 4;  // the case as typed
const GAP: i64      = 1;  // per character skipped between matches
const LEAD_MAX: i64 = 12;

store Hit {
    index: i64; // in the items ranked
    score: i64;
}

private func lower[c: u8] return[u8] {
    if[c >= 65 && c <= 90] {
        return c + 32;
    };
    return c;
}

private func has_upper[s: str] return[bool] {
    over[i = 0 until s.len] {
        if[s[i] >= 65 && s[i] <= 90] {
            return true;
        };
    };
    return false;
}

private func is_sep[c: u8] return[bool] {
    return c == 32 || c == 45 || c == 46 || c == 47 || c == 92 || c == 95 || c == 58;
}

// what matching at byte i of s is worth for where it is
private func place[s: str, i: i64] return[i64] {
    if[i == 0] {
        return WORD + FIRST;
    };
    expr p = s[i - 1];
    if[is_sep[p]] {
        return WORD;
    };
    if[p >= 97 && p <= 122 && s[i] >= 65 && s[i] <= 90] {
        return WORD;
    };
    return 0;
}

private func least[a: i64, b: i64] return[i64] {
    if[a < b] {
        return a;
    };
    return b;
}

/*
 * The best alignment, by dynamic programming over (query byte, text byte):
 * end[j] is the best score with the current query byte matched at j. When
 * `from` is given, from[i * TEXT_MAX + j] records where the previous byte matched.
 */
private func align[query: str, s: str, at: mut slice[i64]] return[i64] {
    expr m = least[query.len as i64, QUERY_MAX];
    expr n = least[s.len as i64, TEXT_MAX];
    if[m == 0] {
        return 0;
    };
    if[m > n] {
        return 0 - 1;
    };
    expr fold = !has_upper[query];
    // a quick refusal, the common case
    mut k = 0;
    mut t = 0;
    limit[t < n && k < m][t += 1] {
        mut c = s[t];
        if[fold] {
            set c = lower[c];
        };
        if[c == query[k]] {
            set k += 1;
        };
    };
    if[k < m] {
        return 0 - 1;
    };

    mut prev: array[i64, 1024];
    mut cur: array[i64, 1024];
    // where each cell came from
    mut from: array[u16, 65536];
    over[i = 0 until m] {
        mut best    = 0 - 1000000; // the best earlier match, less its gap
        mut best_at = 0 - 1;
        over[j = 0 until n] {
            expr jj    = j as i64;
            set cur[j] = 0 - 1000000;
            if[i > 0 && jj >= 2] {
                set best -= GAP;
                expr g = prev[jj - 2] - GAP;
                if[g > best] {
                    set best    = g;
                    set best_at = jj - 2;
                };
            };
            mut c = s[jj];
            if[fold] {
                set c = lower[c];
            };
            if[c != query[i]] {
                continue;
            };
            mut here = MATCH + place[s, jj];
            if[s[jj] == query[i]] {
                set here += EXACT;
            };
            if[i == 0] {
                set cur[j] = here - least[jj, LEAD_MAX];
                continue;
            };
            mut score = best + here;
            mut came  = best_at;
            if[jj >= 1 && prev[jj - 1] + here + RUN >= score] {
                set score = prev[jj - 1] + here + RUN;
                set came  = jj - 1;
            };
            if[came >= 0 && score > 0 - 500000] {
                set cur[j]                           = score;
                set from[(i as i64) * TEXT_MAX + jj] = came as u16;
            };
        };
        over[j = 0 until n] {
            set prev[j] = cur[j];
        };
    };
    mut score = 0 - 1000000;
    mut end   = 0 - 1;
    over[j = 0 until n] {
        if[prev[j] > score] {
            set score = prev[j];
            set end   = j as i64;
        };
    };
    if[end < 0] {
        return 0 - 1;
    };
    mut i = m - 1;
    mut j = end;
    limit[i >= 0][i -= 1] {
        if[i < (at.len as i64)] {
            set at[i] = j;
        };
        if[i > 0] {
            set j = from[i * TEXT_MAX + j] as i64;
        };
    };
    // a match is never negative
    if[score < 0] {
        return 0;
    };
    return score;
}

// how well `query` matches s: -1 not at all, else higher is better
func score[query: str, s: str] return[i64] {
    mut none: array[i64, 1];
    return align[query, s, none[0 until 0]];
}

// score, also filling at[i] with the byte of s that query byte i matched
func match_positions[query: str, s: str, at: mut slice[i64]] return[i64] {
    return align[query, s, at];
}

// is hit a ranked before b: a higher score, then the shorter item, then the
// earlier one
private func before[items: slice[str], a: Hit, b: Hit] return[bool] {
    if[a.score != b.score] {
        return a.score > b.score;
    };
    expr x = items[a.index].len;
    expr y = items[b.index].len;
    if[x != y] {
        return x < y;
    };
    return a.index < b.index;
}

// the best hits.len of the items that match, best first; how many are filled.
// An empty query keeps the items' order.
func rank[query: str, items: slice[str], hits: mut slice[Hit]] return[i64] {
    expr room = hits.len as i64;
    mut n     = 0;
    over[i = 0 until items.len] {
        expr s = score[query, items[i]];
        if[s < 0] {
            continue;
        };
        if[query.len == 0] {
            if[n < room] {
                set hits[n] = Hit[index = i as i64, score = 0];
                set n += 1;
            };
            continue;
        };
        expr h = Hit[index = i as i64, score = s];
        if[n == room && (n == 0 || !before[items, h, hits[n - 1]])] {
            continue;
        };
        mut j = n;
        if[n == room] {
            set j = n - 1;
        } else {
            set n += 1;
        };
        limit[j > 0 && before[items, h, hits[j - 1]]][j -= 1] {
            set hits[j] = hits[j - 1];
        };
        set hits[j] = h;
    };
    return n;
}
