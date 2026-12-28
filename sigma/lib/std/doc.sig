/*
 * std/doc — the documentation generator (book 20.10, D.2.9). `sig doc` only
 * runs a program: ./doc.sig when the project has one, else the toolchain's
 * std/doc/driver.sig, whose main calls run_args[].
 *
 *   sig doc [paths...] [-o DIR] [--html] [--public] [--all] [--title T]
 *   sig doc serve [DIR] [--port N]   serve a site, by default the reference
 *                                    (std/doc/serve.sig)
 *
 *   paths      files and directories (default: .); a directory means every
 *              .sig under it, minus generated files and dot/build dirs
 *   -o DIR     where the pages go (default: build/doc)
 *   --html     HTML pages (with a stylesheet) instead of Markdown
 *   --public   public declarations too, not only exported ones (book 20.3:
 *              `export` marks the stable API, so by default only it is shown)
 *   --all      private declarations too
 *   --title T  the index page's title
 *
 * Per module the page has its header comment, a contents list and, per
 * declaration, its signature, the comment written above it and Zork's
 * English for it: what it takes and returns, its parameter modes, its effect
 * level, its pre/post contracts, its @profile and, for a store, its
 * invariants and ops. The English links the concepts it leans on (own,
 * pre, profiles, ...) to pages of the book's own summaries, written beside
 * the modules (concepts/NAME.md).
 *
 * The facts come from the compiler: `sig explain --facts FILE...` (a
 * record stream, compiler/cli/explain.sig), so the pages say exactly what
 * the parser read. A comment's lines indented by two or more spaces are an
 * example and become a code block.
 *
 * Exit status: 0, 1 when a file did not parse (the others are still
 * written), 2 for a usage error.
 */

use[std::io];
use[std::core::strings];
use[vector from std::collections::vector];
use[vector_new from std::collections::vector];
use[std::collections::text];
use[std::alloc::heap];
use[std::fs::file];
use[std::fs::path];
use[std::fs::dir];
use[std::fs::stat];
use[std::build::walk];
use[std::process::args];
use[std::process::cmd];
use[std::doc::serve];

const USAGE: str = "usage: sig doc [paths...] [-o DIR] [--html] [--public] [--all] [--title T]\n       sig doc serve [DIR] [--port N] [--host H]\n";

const BATCH: i64 = 200; // files per `sig explain --facts`

// ---- strings and lists ---------------------------------------------------------

// the concatenation, on the heap (it lives until the program ends)
func cat[parts: noescape slice[str]] return[str] {
    match text::join[parts, ""] {
        Ok[s] => { return s; },
        Err[e] => { panic["doc: out of memory"]; },
    };
    return "";
}

func push[v: vector[str], s: str] {
    match v.push[s] {
        Ok[n] => {},
        Err[e] => { panic["doc: out of memory"]; },
    };
}

func new_list[] return[vector[str]] {
    return vector_new[str][heap::default_allocator[]];
}

func add[b: inout text::builder, s: str] {
    match b.append[s] {
        Ok[n] => {},
        Err[e] => { panic["doc: out of memory"]; },
    };
}

func new_text[] return[text::builder] {
    return text::builder_new[heap::default_allocator[]];
}

func built[b: text::builder] return[str] {
    match b.to_owned[] {
        Ok[s] => { return cat[[s[..]]]; },
        Err[e] => { panic["doc: out of memory"]; },
    };
    return "";
}

func report[s: str] {
    io::eprint[[s]];
}

// the end of the line starting at i
func eol[s: str, i: i64] return[i64] {
    mut e = i;
    limit[e < s.len as i64 && s[e] != 10 as u8][e += 1] {};
    return e;
}

// is s blank (spaces only)?
func blank[s: str] return[bool] {
    return strings::trim[s].len == 0;
}

// the leading spaces of s
func indent_of[s: str] return[i64] {
    mut i: i64 = 0;
    limit[i < s.len as i64 && s[i] == 32 as u8][i += 1] {};
    return i;
}

// ---- settings ------------------------------------------------------------------

mut G_out: str     = "build/doc";
mut G_html: bool   = false;
mut G_public: bool = false;
mut G_all: bool    = false;
mut G_title: str   = "API documentation";
mut G_sigc: str    = "sig";
mut G_ext: str     = ".md";

// is a declaration of this visibility shown?
func shown[vis: str] return[bool] {
    if[G_all] {
        return true;
    };
    if[vis == "export"] {
        return true;
    };
    return G_public && vis != "private" && vis != "internal";
}

// ---- the files -----------------------------------------------------------------

mut G_found: array[vector[str], 1];

func visit[e: walk::Entry] return[walk::Action] {
    expr nm = path::file_name[e.path];
    if[walk::is_dir[e.kind]] {
        if[e.depth > 0 && walk::skip_dir[nm]] {
            return walk::Action.Skip;
        };
        return walk::Action.Continue;
    };
    if[strings::ends_with[nm, ".sig"] && nm != "build.sig"] {
        mut v = G_found[0];
        push[v, cat[[e.path]]]; // Entry.path is the walk's own buffer
        set G_found[0] = v;
    };
    return walk::Action.Continue;
}

// v sorted bytewise, in place
func sort[v: vector[str]] {
    mut i: i64 = 1;
    limit[i < v.count[]][i += 1] {
        expr x     = v.get[i];
        mut j: i64 = i;
        limit[j > 0 && strings::compare[v.get[j - 1], x] > 0][j -= 1] {
            v.put[j, v.get[j - 1]];
        };
        v.put[j, x];
    };
}

// the .sig files under d, sorted, minus the generated ones
func expand_dir[d: str, out: vector[str]] {
    set G_found[0] = new_list[];
    match walk::walk[d, visit] {
        Ok[n] => {},
        Err[e] => { report[cat[["sig doc: cannot walk ", d, "\n"]]]; },
    };
    mut v = G_found[0];
    sort[v];
    over[k = 0 until v.count[]] {
        mut keep = true;
        match file::load[v.get[k]] {
            Ok[src] => { set keep = !walk::is_generated[src]; },
            Err[e] => {},
        };
        if[keep] {
            push[out, v.get[k]];
        };
    };
}

// ---- names and links ------------------------------------------------------------

// the module name of file p under root: std/uuid.sig under sigma/lib/std is
// std::uuid; under "." it is the path itself, src/ring.sig -> src::ring
func module_name[root: str, p: str] return[str] {
    mut rel = p;
    mut pre = "";
    if[root != "." && root != "./" && !strings::ends_with[root, ".sig"]] {
        mut r = root;
        if[strings::ends_with[r, "/"]] {
            set r = r[0 until r.len - 1] as str;
        };
        if[strings::starts_with[p, r] && p.len > r.len] {
            set rel = p[r.len + 1 until p.len] as str;
            set pre = cat[[path::file_name[r], "::"]];
        };
    } elif[strings::ends_with[root, ".sig"]] {
        set rel = path::file_name[p];
    };
    if[strings::starts_with[rel, "./"]] {
        set rel = rel[2 until rel.len] as str;
    };
    if[strings::ends_with[rel, ".sig"]] {
        set rel = rel[0 until rel.len - 4] as str;
    };
    mut b = new_text[];
    add[b, pre];
    mut i: i64 = 0;
    limit[i < rel.len as i64][i += 1] {
        if[rel[i] == 47 as u8] {
            add[b, "::"];
        } else {
            add[b, rel[i until i + 1] as str];
        };
    };
    return built[b];
}

// a module's page, relative to the output directory: std::uuid -> std/uuid.md
func page_of[m: str] return[str] {
    mut b      = new_text[];
    mut i: i64 = 0;
    limit[i < m.len as i64] {
        if[i + 1 < m.len as i64 && m[i] == 58 as u8 && m[i + 1] == 58 as u8] {
            add[b, "/"];
            set i += 2;
        } else {
            add[b, m[i until i + 1] as str];
            set i += 1;
        };
    };
    add[b, G_ext];
    return built[b];
}

// "../" once per directory in page p (to reach the output root)
func up_of[p: str] return[str] {
    mut b = new_text[];
    over[i = 0 until p.len as i64] {
        if[p[i] == 47 as u8] {
            add[b, "../"];
        };
    };
    return built[b];
}

// an anchor for a declaration name: Ring.push -> ring-push
func anchor_of[name: str] return[str] {
    mut b = new_text[];
    over[i = 0 until name.len as i64] {
        expr c = name[i];
        if[c >= 65 as u8 && c <= 90 as u8] {
            add[b, cat[[[(c + 32) as u8][..] as str]]];
        } elif[c == 46 as u8 || c == 95 as u8] {
            add[b, "-"];
        } else {
            add[b, name[i until i + 1] as str];
        };
    };
    return built[b];
}

// ---- comments as Markdown --------------------------------------------------------

// a comment's text: runs of lines indented two or more spaces are an example
// (a code block); the rest is Markdown as written
func comment_md[b: inout text::builder, t: str] {
    mut in_code = false;
    mut blanks  = 0; // blank lines held back inside an example
    mut at: i64 = 0;
    limit[at <= t.len as i64] {
        expr e    = eol[t, at];
        expr line = t[at until e] as str;
        set at    = e + 1;
        if[blank[line]] {
            if[in_code] {
                set blanks += 1;
            } else {
                add[b, "\n"];
            };
            continue;
        };
        expr code = indent_of[line] >= 2;
        if[code && !in_code] {
            add[b, "\n```sigma\n"];
            set in_code = true;
            set blanks  = 0;
        } elif[!code && in_code] {
            add[b, "```\n\n"];
            set in_code = false;
            set blanks  = 0;
        };
        limit[blanks > 0][blanks -= 1] {
            add[b, "\n"];
        };
        if[in_code] {
            add[b, line[2 until line.len] as str];
        } else {
            add[b, line];
        };
        add[b, "\n"];
    };
    if[in_code] {
        add[b, "```\n"];
    };
}

// ---- one file's facts into a page -------------------------------------------------

mut G_concepts: array[vector[str], 1]; // every concept a page links to
mut G_index: array[vector[str], 1];    // "MODULE\tPAGE\tSUMMARY" per page
mut G_bad: i64 = 0;

func note_concept[c: str] {
    mut v = G_concepts[0];
    over[i = 0 until v.count[]] {
        if[v.get[i] == c] {
            return;
        };
    };
    push[v, cat[[c]]];
    set G_concepts[0] = v;
}

// the first sentence of a header comment (for the index)
func summary_of[t: str] return[str] {
    mut b      = new_text[];
    mut i: i64 = 0;
    // the first paragraph, joined, up to its first ". "
    limit[i < t.len as i64] {
        expr e    = eol[t, i];
        expr line = strings::trim[t[i until e] as str];
        if[line.len == 0 || indent_of[t[i until e] as str] >= 2] {
            break;
        };
        if[i > 0] {
            add[b, " "];
        };
        add[b, line];
        set i = e + 1;
    };
    expr s     = built[b];
    mut k: i64 = 0;
    limit[k + 1 < s.len as i64][k += 1] {
        if[s[k] == 46 as u8 && s[k + 1] == 32 as u8] {
            return s[0 until k + 1] as str;
        };
    };
    return s;
}

// the fields of one item record, as found
store Item {
    mut kind: str;
    mut name: str;
    mut line: str;
    mut vis:  str;
    mut sig:  str;
    mut doc:  str;
    mut say:  str;
    mut see:  str;
}

// the page of the facts [i, end) about one file (from its "file" line);
// root is the path the file was found under
func page[root: str, f: str, i0: i64, end: i64] {
    // the file line
    mut i            = i0;
    expr fe          = eol[f, i];
    expr fpath       = f[i + 5 until fe] as str;
    set i            = fe + 1;
    expr mname       = module_name[root, fpath];
    expr pg          = page_of[mname];
    expr up          = up_of[pg];
    mut mdoc         = new_text[];
    mut body         = new_text[];
    mut toc          = new_text[];
    mut shown_n: i64 = 0;
    mut it           = Item[kind = "", name = "", line = "", vis = "", sig = "", doc = "", say = "", see = ""];
    mut docb         = new_text[];
    limit[i < end] {
        expr e    = eol[f, i];
        expr line = f[i until e] as str;
        set i     = e + 1;
        if[strings::starts_with[line, "mdoc "] || line == "mdoc"] {
            if[line.len > 5] {
                add[mdoc, line[5 until line.len] as str];
            };
            add[mdoc, "\n"];
        } elif[strings::starts_with[line, "item "]] {
            // item KIND NAME LINE VIS
            mut w: array[str, 5];
            mut n: i64 = 0;
            mut s: i64 = 5;
            over[k = 5 to line.len as i64] {
                if[k == line.len as i64 || line[k] == 32 as u8] {
                    if[n < 4] {
                        set w[n] = line[s until k] as str;
                        set n += 1;
                    };
                    set s = k + 1;
                };
            };
            set it   = Item[kind = w[0], name = w[1], line = w[2], vis = w[3], sig = "", doc = "", say = "", see = ""];
            set docb = new_text[];
        } elif[strings::starts_with[line, "sig "]] {
            set it.sig = line[4 until line.len] as str;
        } elif[strings::starts_with[line, "doc "] || line == "doc"] {
            if[line.len > 4] {
                add[docb, line[4 until line.len] as str];
            };
            add[docb, "\n"];
        } elif[strings::starts_with[line, "say "]] {
            set it.say = line[4 until line.len] as str;
        } elif[strings::starts_with[line, "see "]] {
            set it.see = line[4 until line.len] as str;
        } elif[line == "end"] {
            set it.doc = built[docb];
            if[shown[it.vis]] {
                item_md[body, toc, it, fpath, up];
                set shown_n += 1;
            };
        };
    };
    if[shown_n == 0] {
        return;
    };
    expr md = built[mdoc];
    mut b   = new_text[];
    add[b, cat[["# `", mname, "`\n\n"]]];
    if[!blank[md]] {
        comment_md[b, md];
        add[b, "\n"];
    };
    add[b, cat[["*Source: `", fpath, "`*\n\n## Contents\n\n"]]];
    add[b, built[toc]];
    add[b, "\n## Declarations\n\n"];
    add[b, built[body]];
    write_page[pg, mname, built[b], up];
    mut ix = G_index[0];
    push[ix, cat[[mname, "\t", pg, "\t", summary_of[md]]]];
    set G_index[0] = ix;
}

// one declaration: its heading, signature, comment, English and links
func item_md[b: inout text::builder, toc: inout text::builder, it: Item, fpath: str, up: str] {
    expr an = anchor_of[it.name];
    add[toc, cat[["- [`", it.name, "`](#", an, ") ", it.kind, "\n"]]];
    add[b, cat[["<a id=\"", an, "\"></a>\n### `", it.name, "`\n\n"]]];
    if[it.sig.len > 0] {
        add[b, cat[["```sigma\n", it.sig, "\n```\n\n"]]];
    };
    if[!blank[it.doc]] {
        comment_md[b, it.doc];
        add[b, "\n"];
    };
    if[it.say.len > 0] {
        add[b, cat[[it.say, "\n\n"]]];
    };
    if[it.see.len > 0] {
        add[b, "See also: "];
        mut s: i64 = 0;
        mut k: i64 = 0;
        over[i = 0 to it.see.len as i64] {
            if[i == it.see.len as i64 || it.see[i] == 44 as u8] {
                expr c = it.see[s until i] as str;
                if[k > 0] {
                    add[b, ", "];
                };
                add[b, cat[["[", c, "](", up, "concepts/", c, G_ext, ")"]]];
                note_concept[c];
                set k += 1;
                set s = i + 1;
            };
        };
        add[b, cat[[" · `", fpath, ":", it.line, "`\n\n"]]];
    } else {
        add[b, cat[["`", fpath, ":", it.line, "`\n\n"]]];
    };
}

// ---- writing --------------------------------------------------------------------

func save[rel: str, text: str] {
    expr full = cat[[G_out, "/", rel]];
    expr d    = path::parent[full];
    if[d.len > 0 && !stat::is_dir[d]] {
        match dir::create_dir_all[d] {
            Ok[x] => {},
            Err[e] => {},
        };
    };
    match file::save[full, text] {
        Ok[x] => {},
        Err[e] => {
            report[cat[["sig doc: cannot write ", full, "\n"]]];
            set G_bad = 1;
        },
    };
}

// a page as Markdown, or as HTML around it
func write_page[rel: str, title: str, md: str, up: str] {
    if[G_html] {
        save[rel, html_page[title, md, up]];
    } else {
        save[rel, md];
    };
}

// ---- the compiler's facts ----------------------------------------------------------

// `sig explain --facts` over files [i, j) of v: the stream, or "" (reported)
func facts[v: vector[str], i: i64, j: i64] return[str] {
    mut c = cmd::new[];
    c.arg[G_sigc];
    c.arg["explain"];
    c.arg["--facts"];
    over[k = i until j] {
        c.arg[v.get[k]];
    };
    match c.output_any[] {
        Ok[s] => { return cat[[s[..]]]; },
        Err[e] => {
            set G_bad = 1;
            return "";
        },
    };
    return "";
}

// the pages of the files under root (a file or a directory)
func document[root: str] {
    mut v = new_list[];
    if[stat::is_dir[root]] {
        expand_dir[root, v];
    } else {
        push[v, root];
    };
    mut i: i64 = 0;
    limit[i < v.count[]] {
        mut j = i + BATCH;
        if[j > v.count[]] {
            set j = v.count[];
        };
        expr f      = facts[v, i, j];
        mut at: i64 = 0;
        limit[at < f.len as i64] {
            // one "file" record: up to the next
            mut nx = eol[f, at] + 1;
            limit[nx < f.len as i64 && !strings::starts_with[f[nx until f.len] as str, "file "]] {
                set nx = eol[f, nx] + 1;
            };
            if[strings::starts_with[f[at until f.len] as str, "file "]] {
                page[root, f, at, nx];
            };
            set at = nx;
        };
        set i = j;
    };
}

// the concept pages the declarations link to: `sig explain NAME --md`
func concept_pages[] {
    expr v = G_concepts[0];
    mut ix = new_text[];
    add[ix, "# Concepts\n\nThe language concepts these pages link to, as the book states them.\n\n"];
    sort[v];
    over[k = 0 until v.count[]] {
        expr c = v.get[k];
        mut x  = cmd::new[];
        x.arg[G_sigc];
        x.arg["explain"];
        x.arg[c];
        x.arg["--md"];
        match x.output[] {
            Ok[s] => {
                write_page[cat[["concepts/", c, G_ext]], c, cat[[s[..]]], "../"];
                add[ix, cat[["- [", c, "](", c, G_ext, ")\n"]]];
            },
            Err[e] => {},
        };
    };
    if[v.count[] > 0] {
        write_page[cat[["concepts/index", G_ext]], "Concepts", built[ix], "../"];
    };
}

func index_page[] {
    expr v = G_index[0];
    sort[v];
    mut b = new_text[];
    add[b, cat[["# ", G_title, "\n\n"]]];
    if[v.count[] == 0] {
        add[b, "No declarations to show"];
        if[!G_public && !G_all] {
            add[b, " (only exported ones are shown by default: try --public)"];
        };
        add[b, ".\n"];
    } else {
        add[b, "| Module | Summary |\n|---|---|\n"];
    };
    over[k = 0 until v.count[]] {
        expr row  = v.get[k];
        expr t1   = strings::find_byte[row, 9];
        expr rest = row[t1 + 1 until row.len] as str;
        expr t2   = strings::find_byte[rest, 9];
        expr m    = row[0 until t1] as str;
        expr pg   = rest[0 until t2] as str;
        expr sm   = rest[t2 + 1 until rest.len] as str;
        add[b, cat[["| [`", m, "`](", pg, ") | ", sm, " |\n"]]];
    };
    if[G_concepts[0].count[] > 0] {
        add[b, cat[["\nSee also: [the concepts these pages use](concepts/index", G_ext, ").\n"]]];
    };
    write_page[cat[["index", G_ext]], G_title, built[b], ""];
}

// ---- HTML -----------------------------------------------------------------------

const CSS: str = "body{font:16px/1.55 system-ui,sans-serif;max-width:52rem;margin:2rem auto;padding:0 1rem;color:#1d1f21;background:#fff}code,pre{font:14px/1.45 ui-monospace,SFMono-Regular,Menlo,monospace}pre{background:#f4f5f7;padding:.75rem 1rem;overflow:auto;border-radius:6px}:not(pre)>code{background:#f4f5f7;padding:.1rem .3rem;border-radius:4px}h1,h2,h3{line-height:1.25}h3{margin-top:2.2rem;border-top:1px solid #e3e5e8;padding-top:1rem}table{border-collapse:collapse}td,th{border:1px solid #e3e5e8;padding:.35rem .6rem;text-align:left;vertical-align:top}a{color:#0b5fa5}nav{font-size:14px;margin-bottom:1.5rem}@media(prefers-color-scheme:dark){body{background:#15171a;color:#dfe2e6}pre,:not(pre)>code{background:#22262b}td,th,h3{border-color:#30353b}a{color:#6cb6ff}}";

func esc[b: inout text::builder, s: str] {
    over[i = 0 until s.len as i64] {
        expr c = s[i];
        if[c == 60 as u8] {
            add[b, "&lt;"];
        } elif[c == 62 as u8] {
            add[b, "&gt;"];
        } elif[c == 38 as u8] {
            add[b, "&amp;"];
        } elif[c == 34 as u8] {
            add[b, "&quot;"];
        } else {
            add[b, s[i until i + 1] as str];
        };
    };
}

// a link target: a .md page becomes the .html one
func href[b: inout text::builder, u: str] {
    expr h = strings::find_byte[u, 35];
    mut p  = u;
    mut fr = "";
    if[h >= 0] {
        set p  = u[0 until h] as str;
        set fr = u[h until u.len] as str;
    };
    if[strings::ends_with[p, ".md"]] {
        esc[b, p[0 until p.len - 3] as str];
        add[b, ".html"];
    } else {
        esc[b, p];
    };
    esc[b, fr];
}

// inline Markdown: `code`, **strong**, *em*, [text](url), and raw <a id>
func inline[b: inout text::builder, s: str] {
    mut i: i64 = 0;
    expr n     = s.len as i64;
    limit[i < n] {
        expr c = s[i];
        if[c == 96 as u8] {
            mut j = i + 1;
            limit[j < n && s[j] != 96 as u8][j += 1] {};
            if[j < n] {
                add[b, "<code>"];
                esc[b, s[i + 1 until j] as str];
                add[b, "</code>"];
                set i = j + 1;
                continue;
            };
        };
        if[c == 42 as u8 && i + 1 < n && s[i + 1] == 42 as u8] {
            mut j = i + 2;
            limit[j + 1 < n && !(s[j] == 42 as u8 && s[j + 1] == 42 as u8)][j += 1] {};
            if[j + 1 < n] {
                add[b, "<strong>"];
                inline[b, s[i + 2 until j] as str];
                add[b, "</strong>"];
                set i = j + 2;
                continue;
            };
        };
        if[c == 42 as u8 && i + 1 < n && s[i + 1] != 32 as u8] {
            mut j = i + 1;
            limit[j < n && s[j] != 42 as u8][j += 1] {};
            if[j < n] {
                add[b, "<em>"];
                inline[b, s[i + 1 until j] as str];
                add[b, "</em>"];
                set i = j + 1;
                continue;
            };
        };
        if[c == 91 as u8] {
            mut j = i + 1;
            limit[j < n && s[j] != 93 as u8][j += 1] {};
            if[j + 1 < n && s[j + 1] == 40 as u8] {
                mut k = j + 2;
                limit[k < n && s[k] != 41 as u8][k += 1] {};
                if[k < n] {
                    add[b, "<a href=\""];
                    href[b, s[j + 2 until k] as str];
                    add[b, "\">"];
                    inline[b, s[i + 1 until j] as str];
                    add[b, "</a>"];
                    set i = k + 1;
                    continue;
                };
            };
        };
        if[c == 60 as u8 && strings::starts_with[s[i until n] as str, "<a id=\""]] {
            mut j = i;
            limit[j < n && s[j] != 62 as u8][j += 1] {};
            add[b, s[i until j + 1] as str];
            set i = j + 1;
            continue;
        };
        esc[b, s[i until i + 1] as str];
        set i += 1;
    };
}

// a table row's cells
func row_html[b: inout text::builder, line: str, tag: str] {
    expr t = strings::trim[line];
    add[b, "<tr>"];
    mut s: i64 = 1;
    over[i = 1 until t.len as i64] {
        if[t[i] == 124 as u8 && t[i - 1] != 92 as u8] {
            add[b, cat[["<", tag, ">"]]];
            inline[b, strings::trim[t[s until i] as str]];
            add[b, cat[["</", tag, ">"]]];
            set s = i + 1;
        };
    };
    add[b, "</tr>\n"];
}

// the Markdown these pages are written in, as HTML: headings, paragraphs,
// fenced code, tables, lists and the inline forms
func md_html[b: inout text::builder, md: str] {
    mut at: i64   = 0;
    expr n        = md.len as i64;
    mut para      = new_text[];
    mut in_para   = false;
    mut in_list   = false;
    mut in_table  = false;
    mut first_row = false;
    limit[at < n] {
        expr e    = eol[md, at];
        expr line = md[at until e] as str;
        set at    = e + 1;
        expr tl   = strings::trim[line];
        // a block ends
        expr list_item  = strings::starts_with[tl, "- "];
        expr table_line = strings::starts_with[tl, "|"];
        if[in_para && (tl.len == 0 || strings::starts_with[tl, "#"] || strings::starts_with[tl, "```"] || list_item || table_line)] {
            add[b, "<p>"];
            inline[b, built[para]];
            add[b, "</p>\n"];
            set para    = new_text[];
            set in_para = false;
        };
        if[in_list && !list_item] {
            add[b, "</ul>\n"];
            set in_list = false;
        };
        if[in_table && !table_line] {
            add[b, "</table>\n"];
            set in_table = false;
        };
        if[strings::starts_with[tl, "```"]] {
            add[b, "<pre><code>"];
            limit[at < n] {
                expr e2 = eol[md, at];
                expr l2 = md[at until e2] as str;
                set at  = e2 + 1;
                if[strings::starts_with[strings::trim[l2], "```"]] {
                    break;
                };
                esc[b, l2];
                add[b, "\n"];
            };
            add[b, "</code></pre>\n"];
        } elif[strings::starts_with[tl, "#"]] {
            mut h: i64 = 0;
            limit[h < tl.len as i64 && tl[h] == 35 as u8][h += 1] {};
            expr hs = cat[[[(48 + h) as u8][..] as str]];
            add[b, cat[["<h", hs, ">"]]];
            inline[b, strings::trim[tl[h until tl.len] as str]];
            add[b, cat[["</h", hs, ">\n"]]];
        } elif[list_item] {
            if[!in_list] {
                add[b, "<ul>\n"];
                set in_list = true;
            };
            add[b, "<li>"];
            inline[b, tl[2 until tl.len] as str];
            add[b, "</li>\n"];
        } elif[table_line] {
            if[!in_table] {
                add[b, "<table>\n"];
                set in_table  = true;
                set first_row = true;
            };
            if[strings::starts_with[tl, "|---"] || strings::starts_with[tl, "| ---"]] {
                continue;
            };
            if[first_row] {
                row_html[b, tl, "th"];
                set first_row = false;
            } else {
                row_html[b, tl, "td"];
            };
        } elif[strings::starts_with[tl, "<a id="]] {
            inline[b, tl];
            add[b, "\n"];
        } elif[tl.len > 0] {
            if[in_para] {
                add[para, " "];
            };
            add[para, tl];
            set in_para = true;
        };
    };
    if[in_para] {
        add[b, "<p>"];
        inline[b, built[para]];
        add[b, "</p>\n"];
    };
    if[in_list] {
        add[b, "</ul>\n"];
    };
    if[in_table] {
        add[b, "</table>\n"];
    };
}

func html_page[title: str, md: str, up: str] return[str] {
    mut b = new_text[];
    add[
        b,
        "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n<title>",
    ];
    esc[b, title];
    add[b, cat[["</title>\n<style>", CSS, "</style>\n</head>\n<body>\n<nav><a href=\"", up, "index.html\">"]]];
    esc[b, G_title];
    add[b, cat[["</a> · <a href=\"", up, "concepts/index.html\">Concepts</a></nav>\n"]]];
    md_html[b, md];
    add[b, "</body>\n</html>\n"];
    return built[b];
}

// ---- the program -----------------------------------------------------------------

// sig doc [gen|generate] [paths...] [options]: the arguments as given
func run_args[] return[i64] {
    // sig doc serve ...: after the wrapper's --sigc PATH, or after "doc"
    // when sig runs this in-process
    mut first: i64 = 1;
    if[args::count[] > first + 1 && args::get[first] == "--sigc"] {
        set first += 2;
    };
    if[args::count[] > first && args::get[first] == "doc"] {
        set first += 1;
    };
    if[args::count[] > first && args::get[first] == "serve"] {
        return serve::run[first + 1];
    };
    cmd::set_echo[false];
    set G_concepts[0] = new_list[];
    set G_index[0]    = new_list[];
    mut roots         = new_list[];
    mut i: i64        = 1;
    limit[i < args::count[]][i += 1] {
        expr a = args::get[i];
        if[a == "--sigc" && i + 1 < args::count[]] {
            set i += 1;
            set G_sigc = cat[[args::get[i]]];
        } elif[(a == "-o" || a == "--out") && i + 1 < args::count[]] {
            set i += 1;
            set G_out = cat[[args::get[i]]];
        } elif[a == "--title" && i + 1 < args::count[]] {
            set i += 1;
            set G_title = cat[[args::get[i]]];
        } elif[a == "--html"] {
            set G_html = true;
            set G_ext  = ".html";
        } elif[a == "--md"] {
            set G_html = false;
            set G_ext  = ".md";
        } elif[a == "--public"] {
            set G_public = true;
        } elif[a == "--all"] {
            set G_all = true;
        } elif[a == "-h" || a == "--help"] {
            io::print[USAGE];
            return 0;
        } elif[(a == "gen" || a == "generate") && roots.count[] == 0] {
            // the subcommand (the only one so far)
        } elif[strings::starts_with[a, "-"]] {
            report[cat[["sig doc: unknown option ", a, "\n", USAGE]]];
            return 2;
        } else {
            push[roots, cat[[a]]];
        };
    };
    if[roots.count[] == 0] {
        push[roots, "."];
    };
    over[k = 0 until roots.count[]] {
        expr r = roots.get[k];
        if[!stat::exists[r]] {
            report[cat[["sig doc: no such file or directory: ", r, "\n"]]];
            return 2;
        };
        document[r];
    };
    concept_pages[];
    index_page[];
    io::print[f"sig doc: {G_index[0].count[]} modules, {G_concepts[0].count[]} concepts -> {G_out}/index{G_ext}\n"];
    return G_bad;
}
