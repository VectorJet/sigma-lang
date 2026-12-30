/*
 * term/highlight — syntax highlighting as byte-range spans tagged with a
 * group (keyword, string, comment, ...), a theme mapping groups to colors
 * and attributes, and a small table-driven lexer with presets for common
 * languages. Anything that produces spans (another lexer, a language
 * server's semantic tokens) can feed the same views: Spans is the interface.
 *
 *   mut sp   = highlight::spans_new[4096];
 *   expr lang = highlight::lang_for["sig"];
 *   highlight::lex[addr[lang], src, addr[sp]];
 *   expr th  = highlight::theme_default[];
 *   // th.fg_of[g], th.attr_of[g] for each span's group
 *
 * The lexer is line-agnostic (block comments and strings may span lines)
 * and allocates only to grow the spans; the language tables are
 * space-separated word lists.
 */
mode[functional];
use[max, min from std::core::order];
use[term::screen];
use[Block, alloc, grow, next_cap, put, word from term::heapbuf];

// groups
const G_NONE: i64      = 0;
const G_KEYWORD: i64   = 1;
const G_TYPE: i64      = 2;
const G_FUNCTION: i64  = 3;
const G_STRING: i64    = 4;
const G_NUMBER: i64    = 5;
const G_COMMENT: i64   = 6;
const G_OPERATOR: i64  = 7;
const G_PUNCT: i64     = 8;
const G_CONSTANT: i64  = 9;  // true / false / null and ALL_CAPS names
const G_ATTRIBUTE: i64 = 10; // @name, #[..], decorators
const G_ESCAPE: i64    = 11; // \n inside strings
const G_HEADING: i64   = 12; // markup
const G_EMPHASIS: i64  = 13;
const G_STRONG: i64    = 14;
const G_LINK: i64      = 15;
const G_CODE: i64      = 16; // inline code in markup
const G_ADDED: i64     = 17; // diff
const G_REMOVED: i64   = 18;
const G_META: i64      = 19; // diff headers, preprocessor lines
const G_PROPERTY: i64  = 20; // object keys, fields after '.'
const G_VARIABLE: i64  = 21; // a name a binding introduces (let x, expr x)
const G_DEFINE: i64    = 22; // a function or type name where it is defined
const G_COUNT: i64     = 23;

// ---- spans ---------------------------------------------------------------------------------------------

/*
 * Spans in increasing start order (add them that way; the lexer does).
 * Gaps are unstyled text. A cursor makes in-order lookups O(1).
 */
store Spans {
    mut data:  Block; // (start, end, group) triples
    mut count: i64;
    mut cap:   i64;
    mut hint:  i64;

    op add[self: noescape ptr[Spans], start: i64, end: i64, g: i64] {
        if[end <= start || g == G_NONE] { return; };
        // merge with the previous span when it continues it
        if[self.count > 0] {
            expr k = self.count - 1;
            if[word[self.data, k * 3 + 1] == start && word[self.data, k * 3 + 2] == g] {
                put[self.data, k * 3 + 1, end];
                return;
            };
        };
        if[self.count >= self.cap] {
            expr nc       = next_cap[self.cap, self.count + 1];
            set self.data = grow[self.data, self.cap * 24, nc * 24];
            set self.cap  = nc;
        };
        put[self.data, self.count * 3, start];
        put[self.data, self.count * 3 + 1, end];
        put[self.data, self.count * 3 + 2, g];
        set self.count += 1;
    }

    op clear[self: noescape ptr[Spans]] { set self.count = 0; set self.hint = 0; }
    op start_of[self: noescape ptr[Spans], k: i64] return[i64] { return word[self.data, k * 3]; }
    op end_of[self: noescape ptr[Spans], k: i64] return[i64] { return word[self.data, k * 3 + 1]; }
    op group_of[self: noescape ptr[Spans], k: i64] return[i64] { return word[self.data, k * 3 + 2]; }

    // the group at byte `at` (G_NONE between spans)
    op at[self: noescape ptr[Spans], at: i64] return[i64] {
        if[self.count == 0] { return G_NONE; };
        mut k = min[self.hint, self.count - 1];
        if[word[self.data, k * 3] > at] {
            // binary search back
            mut lo: i64 = 0;
            mut hi      = k;
            limit[lo < hi] {
                expr mid = (lo + hi) / 2;
                if[word[self.data, mid * 3 + 1] <= at] { set lo = mid + 1; } else { set hi = mid; };
            };
            set k = lo;
        };
        limit[k < self.count && word[self.data, k * 3 + 1] <= at] { set k += 1; };
        set self.hint = k;
        if[k < self.count && word[self.data, k * 3] <= at] { return word[self.data, k * 3 + 2]; };
        return G_NONE;
    }

    // the end of the run of bytes from `at` that share at[at]'s group, capped at `stop`
    op run_end[self: noescape ptr[Spans], at: i64, stop: i64] return[i64] {
        self.at[at];
        expr k = self.hint;
        if[k >= self.count] { return stop; };
        if[word[self.data, k * 3] <= at] { return min[word[self.data, k * 3 + 1], stop]; };
        return min[word[self.data, k * 3], stop];
    }
}

func spans_new[cap: i64] return[Spans] {
    return Spans[data = alloc[max[cap, 1] * 24], count = 0, cap = max[cap, 1], hint = 0];
}

// ---- theme ---------------------------------------------------------------------------------------------

store Theme {
    mut fgs:   Block;
    mut attrs: Block;
    mut bgs:   Block;

    op fg_of[self: Theme, g: i64] return[i64] {
        if[g < 0 || g >= G_COUNT] { return word[self.fgs, 0]; };
        return word[self.fgs, g];
    }
    op attr_of[self: Theme, g: i64] return[i64] {
        if[g < 0 || g >= G_COUNT] { return 0; };
        return word[self.attrs, g];
    }
    // a background for the group (screen::TRANSPARENT: keep the view's)
    op bg_of[self: Theme, g: i64] return[i64] {
        if[g < 0 || g >= G_COUNT] { return screen::TRANSPARENT; };
        return word[self.bgs, g];
    }
    op style_group[self: Theme, g: i64, fg: i64, attr: i64] return[Theme] {
        if[g >= 0 && g < G_COUNT] { put[self.fgs, g, fg]; put[self.attrs, g, attr]; };
        return self;
    }
    op group_bg[self: Theme, g: i64, bg: i64] return[Theme] {
        if[g >= 0 && g < G_COUNT] { put[self.bgs, g, bg]; };
        return self;
    }
}

func theme_plain[] return[Theme] {
    expr t     = Theme[fgs = alloc[G_COUNT * 8], attrs = alloc[G_COUNT * 8], bgs = alloc[G_COUNT * 8]];
    mut g: i64 = 0;
    limit[g < G_COUNT][g += 1] {
        put[t.fgs, g, screen::default_fg[]];
        put[t.attrs, g, 0];
        put[t.bgs, g, screen::TRANSPARENT];
    };
    return t;
}

// a dark-terminal palette in xterm-256 colors (safe on 256-color terminals and downsampled below that)
func theme_default[] return[Theme] {
    expr t = theme_plain[];
    t.style_group[G_KEYWORD, screen::indexed[176], screen::ATTR_BOLD];
    t.style_group[G_TYPE, screen::indexed[80], 0];
    t.style_group[G_FUNCTION, screen::indexed[111], 0];
    t.style_group[G_STRING, screen::indexed[150], 0];
    t.style_group[G_NUMBER, screen::indexed[215], 0];
    t.style_group[G_COMMENT, screen::indexed[244], screen::ATTR_ITALIC];
    t.style_group[G_OPERATOR, screen::indexed[117], 0];
    t.style_group[G_PUNCT, screen::indexed[250], 0];
    t.style_group[G_CONSTANT, screen::indexed[209], 0];
    t.style_group[G_ATTRIBUTE, screen::indexed[221], 0];
    t.style_group[G_ESCAPE, screen::indexed[180], screen::ATTR_BOLD];
    t.style_group[G_HEADING, screen::indexed[75], screen::ATTR_BOLD];
    t.style_group[G_EMPHASIS, screen::default_fg[], screen::ATTR_ITALIC];
    t.style_group[G_STRONG, screen::default_fg[], screen::ATTR_BOLD];
    t.style_group[G_LINK, screen::indexed[39], screen::ATTR_UNDERLINE];
    t.style_group[G_CODE, screen::indexed[180], 0];
    t.style_group[G_ADDED, screen::indexed[114], 0];
    t.style_group[G_REMOVED, screen::indexed[203], 0];
    t.style_group[G_META, screen::indexed[110], screen::ATTR_BOLD];
    t.style_group[G_PROPERTY, screen::indexed[117], 0];
    t.style_group[G_VARIABLE, screen::indexed[189], 0];
    t.style_group[G_DEFINE, screen::indexed[111], screen::ATTR_BOLD];
    return t;
}

// ---- languages -----------------------------------------------------------------------------------------

store Lang {
    mut name:        str;
    mut keywords:    str; // space separated
    mut types:       str;
    mut constants:   str;
    mut line_cmt:    str;  // "//" (empty: none)
    mut line_cmt2:   str;  // a second one, e.g. "#"
    mut block_open:  str;  // "/*"
    mut block_close: str;
    mut quotes:      str;  // string delimiters, e.g. "\"'`"
    mut attr_char:   i64;  // '@' / '#' starts an attribute name (0: none)
    mut call_chars:  str;  // an identifier before one of these is a function: "(" or "(["
    mut cap_types:   bool; // Capitalized names are types
    mut keys:        bool; // a string before ':' is a property (JSON)
    // context
    mut def_fns:     str;  // the name after one of these is a function being defined
    mut def_types:   str;  // ... a type being defined
    mut binders:     str;  // ... a variable being bound
    mut colon_types: bool; // a name after ':' is a type (annotations)
    mut nest_cmt:    bool; // block comments nest
    mut interp:      str;  // opens an interpolation inside a string, e.g. "${" (closed by '}')
}

func lang_plain[] return[Lang] {
    return Lang[
        name = "text",
        keywords = "",
        types = "",
        constants = "",
        line_cmt = "",
        line_cmt2 = "",
        block_open = "",
        block_close = "",
        quotes = "",
        attr_char = 0,
        call_chars = "",
        cap_types = false,
        keys = false,
        def_fns = "",
        def_types = "",
        binders = "",
        colon_types = false,
        nest_cmt = false,
        interp = "",
    ];
}

func lang_sigma[] return[Lang] {
    mut l             = lang_plain[];
    set l.name        = "sigma";
    set l.keywords    = "func op store expr mut set return if elif else limit match use mode private export const break continue as from in until isolated noescape own unsafe caps kind value interface defer test while for type";
    set l.types       = "i8 i16 i32 i64 u8 u16 u32 u64 f32 f64 bool str cstr ptr rawptr slice array view usize isize";
    set l.constants   = "true false null Ok Err None Some";
    set l.line_cmt    = "//";
    set l.block_open  = "/*"; set l.block_close = "*/";
    set l.quotes      = "\"'";
    set l.attr_char   = 64;
    set l.call_chars  = "[(";
    set l.cap_types   = true;
    set l.def_fns     = "func op";
    set l.def_types   = "store kind value interface";
    set l.binders     = "expr mut";
    set l.colon_types = true;
    return l;
}

func lang_c[] return[Lang] {
    mut l            = lang_plain[];
    set l.name       = "c";
    set l.keywords   = "auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while _Bool _Atomic _Noreturn _Static_assert alignas alignof class namespace template typename public private protected virtual override new delete using try catch throw constexpr nullptr";
    set l.types      = "void char short int long float double signed unsigned bool size_t ssize_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t uintptr_t intptr_t FILE";
    set l.constants  = "true false NULL";
    set l.line_cmt   = "//";
    set l.line_cmt2  = "#";
    set l.block_open = "/*"; set l.block_close = "*/";
    set l.quotes     = "\"'";
    set l.call_chars = "(";
    set l.def_types  = "struct union enum class namespace typedef";
    return l;
}

func lang_js[] return[Lang] {
    mut l            = lang_plain[];
    set l.name       = "javascript";
    set l.keywords   = "async await break case catch class const continue debugger default delete do else export extends finally for from function if import in instanceof let new of return static super switch this throw try typeof var void while with yield type interface enum implements namespace declare readonly as satisfies keyof abstract private public protected";
    set l.types      = "string number boolean any unknown never object symbol bigint void Array Promise Record Map Set";
    set l.constants  = "true false null undefined NaN Infinity";
    set l.line_cmt   = "//";
    set l.block_open = "/*"; set l.block_close = "*/";
    set l.quotes     = "\"'`";
    set l.attr_char  = 64;
    set l.call_chars = "(";
    set l.cap_types  = true;
    set l.def_fns    = "function";
    set l.def_types  = "class interface type enum namespace";
    set l.binders    = "let const var";
    set l.interp     = "${";
    return l;
}

func lang_rust[] return[Lang] {
    mut l             = lang_plain[];
    set l.name        = "rust";
    set l.keywords    = "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return self Self static struct super trait type unsafe use where while macro_rules";
    set l.types       = "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String Vec Option Result Box";
    set l.constants   = "true false None Some Ok Err";
    set l.line_cmt    = "//";
    set l.block_open  = "/*"; set l.block_close = "*/";
    set l.quotes      = "\"";
    set l.attr_char   = 35;
    set l.call_chars  = "(!";
    set l.cap_types   = true;
    set l.def_fns     = "fn";
    set l.def_types   = "struct enum trait type union mod";
    set l.binders     = "let";
    set l.colon_types = true;
    set l.nest_cmt    = true;
    return l;
}

func lang_zig[] return[Lang] {
    mut l             = lang_plain[];
    set l.name        = "zig";
    set l.keywords    = "addrspace align allowzero and anyframe anytype asm async await break callconv catch comptime const continue defer else enum errdefer error export extern fn for if inline noalias noinline nosuspend opaque or orelse packed pub resume return linksection struct suspend switch test threadlocal try union unreachable usingnamespace var volatile while";
    set l.types       = "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f16 f32 f64 f128 bool void noreturn type anyerror comptime_int comptime_float c_int c_char";
    set l.constants   = "true false null undefined";
    set l.line_cmt    = "//";
    set l.quotes      = "\"'";
    set l.attr_char   = 64;
    set l.call_chars  = "(";
    set l.cap_types   = true;
    set l.def_fns     = "fn";
    set l.binders     = "const var";
    set l.colon_types = true;
    return l;
}

func lang_go[] return[Lang] {
    mut l            = lang_plain[];
    set l.name       = "go";
    set l.keywords   = "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var";
    set l.types      = "bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any";
    set l.constants  = "true false nil iota";
    set l.line_cmt   = "//";
    set l.block_open = "/*"; set l.block_close = "*/";
    set l.quotes     = "\"'`";
    set l.call_chars = "(";
    set l.def_fns    = "func";
    set l.def_types  = "type";
    set l.binders    = "var const";
    return l;
}

func lang_python[] return[Lang] {
    mut l            = lang_plain[];
    set l.name       = "python";
    set l.keywords   = "and as assert async await break class continue def del elif else except finally for from global if import in is lambda nonlocal not or pass raise return try while with yield match case";
    set l.types      = "int float str bytes bool list dict set tuple object type";
    set l.constants  = "True False None self";
    set l.line_cmt   = "#";
    set l.quotes     = "\"'";
    set l.attr_char  = 64;
    set l.call_chars = "(";
    set l.cap_types  = true;
    set l.def_fns    = "def";
    set l.def_types  = "class";
    return l;
}

func lang_shell[] return[Lang] {
    mut l           = lang_plain[];
    set l.name      = "shell";
    set l.keywords  = "if then else elif fi for while until do done case esac in function return local export readonly set unset shift exit break continue source alias";
    set l.constants = "true false";
    set l.line_cmt  = "#";
    set l.quotes    = "\"'";
    set l.attr_char = 36;
    set l.def_fns   = "function";
    set l.interp    = "$(";
    return l;
}

func lang_json[] return[Lang] {
    mut l           = lang_plain[];
    set l.name      = "json";
    set l.constants = "true false null";
    set l.quotes    = "\"";
    set l.keys      = true;
    return l;
}

func lang_toml[] return[Lang] {
    mut l           = lang_plain[];
    set l.name      = "toml";
    set l.constants = "true false";
    set l.line_cmt  = "#";
    set l.quotes    = "\"'";
    return l;
}

// the preset for a file type or extension ("sig", "rs", "ts", "py", ...); lang_plain[] when unknown
func lang_for[ft: str] return[Lang] {
    if[eq[ft, "sig"] || eq[ft, "sigs"] || eq[ft, "sigma"]] { return lang_sigma[]; };
    if[eq[ft, "c"] || eq[ft, "h"] || eq[ft, "cpp"] || eq[ft, "cc"] || eq[ft, "hpp"]] { return lang_c[]; };
    if[eq[ft, "js"] || eq[ft, "ts"] || eq[ft, "jsx"] || eq[ft, "tsx"] || eq[ft, "javascript"] || eq[ft, "typescript"]] { return lang_js[]; };
    if[eq[ft, "rs"] || eq[ft, "rust"]] { return lang_rust[]; };
    if[eq[ft, "zig"]] { return lang_zig[]; };
    if[eq[ft, "go"]] { return lang_go[]; };
    if[eq[ft, "py"] || eq[ft, "python"]] { return lang_python[]; };
    if[eq[ft, "sh"] || eq[ft, "bash"] || eq[ft, "shell"] || eq[ft, "zsh"]] { return lang_shell[]; };
    if[eq[ft, "json"]] { return lang_json[]; };
    if[eq[ft, "toml"]] { return lang_toml[]; };
    return lang_plain[];
}

private func eq[a: str, b: str] return[bool] {
    if[a.len != b.len] { return false; };
    mut i: i64 = 0;
    limit[i < (a.len as i64)][i += 1] { if[a[i] != b[i]] { return false; }; };
    return true;
}

// ---- lexer ---------------------------------------------------------------------------------------------

private func is_ident_start[c: i64] return[bool] {
    return (c >= 97 && c <= 122) || (c >= 65 && c <= 90) || c == 95 || c >= 128;
}

private func is_ident[c: i64] return[bool] {
    return is_ident_start[c] || (c >= 48 && c <= 57);
}

private func is_digit[c: i64] return[bool] { return c >= 48 && c <= 57; }

private func starts_at[s: str, i: i64, p: str] return[bool] {
    if[p.len == 0 || i + (p.len as i64) > (s.len as i64)] { return false; };
    mut k: i64 = 0;
    limit[k < (p.len as i64)][k += 1] { if[s[i + k] != p[k]] { return false; }; };
    return true;
}

// is s[a until b] one of the space-separated words of `list`
private func in_list[list: str, s: str, a: i64, b: i64] return[bool] {
    expr n     = b - a;
    mut i: i64 = 0;
    limit[i < (list.len as i64)] {
        mut j = i;
        limit[j < (list.len as i64) && list[j] != 32] { set j += 1; };
        if[j - i == n] {
            mut k: i64 = 0;
            limit[k < n && list[i + k] == s[a + k]] { set k += 1; };
            if[k == n] { return true; };
        };
        set i = j + 1;
    };
    return false;
}

private func has_char[set_chars: str, c: i64] return[bool] {
    mut i: i64 = 0;
    limit[i < (set_chars.len as i64)][i += 1] { if[set_chars[i] as i64 == c] { return true; }; };
    return false;
}

private func all_caps[s: str, a: i64, b: i64] return[bool] {
    if[b - a < 2] { return false; };
    mut letters = false;
    mut i       = a;
    limit[i < b][i += 1] {
        expr c = s[i] as i64;
        if[c >= 97 && c <= 122] { return false; };
        if[c >= 65 && c <= 90] { set letters = true; };
    };
    return letters;
}

// context the lexer carries from token to token
private const C_NONE: i64  = 0;
private const C_FN: i64    = 1; // after a def_fns keyword
private const C_TYPE: i64  = 2; // after a def_types keyword
private const C_BIND: i64  = 3; // after a binder
private const C_DOT: i64   = 4; // after '.'
private const C_COLON: i64 = 5; // after ':' (annotations)

/*
 * Tag src with lang's groups, appending to `out` (cleared first).
 *
 * Beyond the word lists the lexer keeps a little context: the name after
 * `func` / `fn` / `def` is a definition (G_DEFINE), after `store` /
 * `struct` / `class` a type definition, after `let` / `expr` a variable;
 * a name after '.' is a property, or a method when it is called; in
 * annotated languages a name after ':' is a type. Block comments nest
 * where the language says so, and interpolations inside strings (`${..}`)
 * are lexed as code.
 */
func lex[lang: noescape ptr[Lang], src: str, out: noescape ptr[Spans]] {
    out.clear[];
    lex_range[lang, src, 0, src.len as i64, out];
}

private func lex_range[lang: noescape ptr[Lang], src: str, a: i64, n: i64, out: noescape ptr[Spans]] {
    mut i: i64 = a;
    mut ctx    = C_NONE;
    limit[i < n] {
        expr c = src[i] as i64;
        // comments
        if[starts_at[src, i, lang.line_cmt] || starts_at[src, i, lang.line_cmt2]] {
            mut j = i;
            limit[j < n && src[j] != 10] { set j += 1; };
            out.add[i, j, G_COMMENT];
            set i = j;
            continue;
        };
        if[starts_at[src, i, lang.block_open]] {
            mut depth: i64 = 1;
            mut j          = i + (lang.block_open.len as i64);
            limit[j < n && depth > 0] {
                if[lang.nest_cmt && starts_at[src, j, lang.block_open]] {
                    set depth += 1;
                    set j += lang.block_open.len as i64;
                } elif[starts_at[src, j, lang.block_close]] {
                    set depth -= 1;
                    set j += lang.block_close.len as i64;
                } else {
                    set j += 1;
                };
            };
            set j = min[j, n];
            out.add[i, j, G_COMMENT];
            set i = j;
            continue;
        };
        // strings
        if[has_char[lang.quotes, c]] {
            mut j   = i + 1;
            mut seg = i;
            limit[j < n && src[j] as i64 != c] {
                if[src[j] == 92 && j + 1 < n] {
                    out.add[seg, j, G_STRING];
                    expr e = j + 2;
                    out.add[j, e, G_ESCAPE];
                    set j   = e;
                    set seg = e;
                    continue;
                };
                if[c != 39 && starts_at[src, j, lang.interp]] {
                    // an interpolation: code up to the matching '}' / ')'
                    out.add[seg, j, G_STRING];
                    expr open_n = lang.interp.len as i64;
                    expr opener = lang.interp[open_n - 1] as i64;
                    mut closer  = 125;
                    if[opener == 40] { set closer = 41; };
                    mut depth: i64 = 1;
                    mut k          = j + open_n;
                    limit[k < n && depth > 0] {
                        if[src[k] as i64 == opener] { set depth += 1; };
                        if[src[k] as i64 == closer] { set depth -= 1; if[depth == 0] { break; }; };
                        set k += 1;
                    };
                    out.add[j, j + open_n, G_ESCAPE];
                    lex_range[lang, src, j + open_n, k, out];
                    expr after = min[k + 1, n];
                    out.add[k, after, G_ESCAPE];
                    set j   = after;
                    set seg = after;
                    continue;
                };
                // single and double quotes end at the line (backticks and Sigma strings may not)
                if[src[j] == 10 && c != 96] { break; };
                set j += 1;
            };
            if[j < n && src[j] as i64 == c] { set j += 1; };
            mut g = G_STRING;
            if[lang.keys] {
                mut k = j;
                limit[k < n && (src[k] == 32 || src[k] == 9)] { set k += 1; };
                if[k < n && src[k] == 58] { set g = G_PROPERTY; };
            };
            out.add[seg, j, g];
            set i   = j;
            set ctx = C_NONE;
            continue;
        };
        // numbers
        if[is_digit[c] || (c == 46 && i + 1 < n && is_digit[src[i + 1] as i64])] {
            mut j = i + 1;
            limit[j < n && (is_ident[src[j] as i64] || src[j] == 46)] {
                // 1..2 is a range, not a number
                if[src[j] == 46 && j + 1 < n && src[j + 1] == 46] { break; };
                set j += 1;
            };
            out.add[i, j, G_NUMBER];
            set i   = j;
            set ctx = C_NONE;
            continue;
        };
        // attributes
        if[lang.attr_char != 0 && c == lang.attr_char && i + 1 < n && (is_ident_start[src[i + 1] as i64] || src[i + 1] == 91 || src[i + 1] == 123)] {
            mut j = i + 1;
            if[src[j] == 91] {
                limit[j < n && src[j] != 93 && src[j] != 10] { set j += 1; };
                set j = min[j + 1, n];
            } else {
                limit[j < n && is_ident[src[j] as i64]] { set j += 1; };
            };
            out.add[i, j, G_ATTRIBUTE];
            set i = j;
            continue;
        };
        // words
        if[is_ident_start[c]] {
            mut j = i + 1;
            limit[j < n && is_ident[src[j] as i64]] { set j += 1; };
            expr called = j < n && has_char[lang.call_chars, src[j] as i64];
            mut g       = G_NONE;
            mut next    = C_NONE;
            if[in_list[lang.keywords, src, i, j]] {
                set g = G_KEYWORD;
                if[in_list[lang.def_fns, src, i, j]] {
                    set next = C_FN;
                } elif[in_list[lang.def_types, src, i, j]] {
                    set next = C_TYPE;
                } elif[in_list[lang.binders, src, i, j]] {
                    set next = C_BIND;
                };
                // `mut` after a binder keeps binding: expr / let mut x
                if[ctx == C_BIND] { set next = C_BIND; };
            } elif[ctx == C_FN || ctx == C_TYPE] {
                set g = G_DEFINE;
            } elif[in_list[lang.types, src, i, j]] {
                set g = G_TYPE;
            } elif[in_list[lang.constants, src, i, j]] {
                set g = G_CONSTANT;
            } elif[ctx == C_BIND] {
                set g = G_VARIABLE;
            } elif[ctx == C_DOT] {
                if[called] { set g = G_FUNCTION; } else { set g = G_PROPERTY; };
            } elif[ctx == C_COLON] {
                set g = G_TYPE;
            } elif[all_caps[src, i, j]] {
                set g = G_CONSTANT;
            } elif[called] {
                set g = G_FUNCTION;
            } elif[lang.cap_types && c >= 65 && c <= 90] {
                set g = G_TYPE;
            };
            out.add[i, j, g];
            set i   = j;
            set ctx = next;
            continue;
        };
        if[c == 32 || c == 9 || c == 13] { set i += 1; continue; };
        // :: is a path, not an annotation
        if[c == 58 && i + 1 < n && src[i + 1] == 58] {
            out.add[i, i + 2, G_PUNCT];
            set i += 2;
            set ctx = C_NONE;
            continue;
        };
        set ctx = C_NONE;
        if[c == 46 && !(i + 1 < n && src[i + 1] == 46)] {
            set ctx = C_DOT;
        } elif[c == 58 && lang.colon_types] {
            set ctx = C_COLON;
        };
        if[has_char["+-*/%=<>!&|^~?:", c]] {
            out.add[i, i + 1, G_OPERATOR];
        } elif[has_char["()[]{}.,;", c]] {
            out.add[i, i + 1, G_PUNCT];
        };
        set i += 1;
    };
}
