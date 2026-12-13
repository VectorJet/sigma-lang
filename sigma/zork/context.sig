/*
 * zork/context — the structured error context (book 23.11, 23.12).
 *
 * A phase that is about to report fills in what it knows, then calls
 * zork_report. The renderer prints what is set; the grammar engine (next)
 * will turn the same fields into an English explanation. Every field is
 * cleared after each report, so context never leaks into the next one.
 *
 *   field      setter                    book 23.12 row
 *   note       zork_note[text]           the `= note` detail line
 *   because    zork_because[text]        the `= because` provenance line
 *   ref        zork_ref[section]         book section that defines the rule
 *   symbol     zork_symbol[p, n]         Semantic: symbol name
 *   expected   zork_expected[text]       Semantic: expected type / Parser: expected token
 *   actual     zork_actual[text]         Semantic: actual type / Parser: current token
 *   suggestion zork_suggestion[p, n]     the name a fix suggests writing (unquoted)
 *   module     zork_module[p, n]         the module alias or path that name lives in
 *   what       zork_what[text]           node kind, store, section, object ... (free form)
 *   where      zork_where[text]          the construct the error is in ("the function 'f'")
 *   callee     zork_callee[p, n]         Semantic: the function a call is to (unquoted)
 *   param      zork_param[p, n]          Semantic: the parameter an argument is for (unquoted)
 *   verb       zork_verb[text]           the call's verb phrase, from @zork frame ("fill a buffer")
 *   earlier    zork_earlier[line, code]  an earlier report of the same name (zork/zork sets it)
 *   line       zork_line[n]              a line the fix refers to (where the binding is declared)
 *   choices    zork_choices[text]        the names that would fit, quoted and joined: "'a' or 'b'"
 *   role       zork_role[text]           the parameter's role, from @zork frame ("the buffer to fill")
 *   insert     zork_insert[text]         Parser: what a fix adds, with where ("',' before '2'")
 *   remove     zork_remove[text]         Parser: what a fix deletes or replaces ("';'")
 *   why        zork_why[text]            the reporter's own `= why:` (replaces the templates)
 *   fix        zork_fix[text]            the reporter's own `= fix:` (replaces the templates)
 *   try        zork_try[text]            corrected code for a `= try:` row; '\n' between lines
 *   reason     zork_reason[text]         short reason key under the code (picks templates)
 *   origin     zork_origin[phase]        the reporting phase: the banner uses it, not the code letter
 *   edits      zork_edit[start, end, text, applicability]
 *                                        span edits; the renderer applies machine edits to make `= try:`
 *
 * A reporter that sets why or fix knows that row better than the code's
 * generic templates do: the row it sets wins, and the other row still comes
 * from the grammar engine (its templates, or the frame defaults). A reporter
 * that sets try, or adds edits, gets a `= try:` row: the renderer applies the
 * edits to the source line, or shows zork_try's text when it is set.
 *
 * An edit span is a pair of positions (line << 24 | column, column 1-based)
 * over the reporter's source, with the start included and the end excluded.
 * Insertions have start == end. Applicability is 0 for a change the tool may
 * apply on its own (`machine`), 1 when it needs asking (`maybe`), and 2 for a
 * placeholder that needs a person (`placeholder`); `= try:` shows only
 * machine edits. The renderer draws the line holding the first machine edit.
 *
 * Strings are C strings (or a byte range for the symbol) owned by the caller;
 * they must stay alive until the report is emitted.
 */

use[cstr_addr, cstr_at, fe_alloc, fe_perm_begin, fe_perm_end from rt];

// how many edits one report may carry
const ZORK_MAX_EDITS: i64        = 8;
const ZORK_EDIT_MACHINE: i64     = 0;
const ZORK_EDIT_MAYBE: i64       = 1;
const ZORK_EDIT_PLACEHOLDER: i64 = 2;

mut G_note: i64           = 0;
mut G_because: i64        = 0;
mut G_decl: i64           = 0; // sigdecl's reading of the declaration involved (book 23.21.5)
mut G_ref: i64            = 0;
mut G_sym: i64            = 0;
mut G_sym_len: i64        = 0;
mut G_expected: i64       = 0;
mut G_actual: i64         = 0;
mut G_suggestion: i64     = 0;
mut G_suggestion_len: i64 = 0;
mut G_module: i64         = 0;
mut G_module_len: i64     = 0;
mut G_callee: i64         = 0;
mut G_callee_len: i64     = 0;
mut G_param: i64          = 0;
mut G_param_len: i64      = 0;
mut G_verb: i64           = 0;
mut G_role: i64           = 0;
mut G_choices: i64        = 0;
mut G_line: i64           = 0;
mut G_earlier: i64        = 0;
mut G_earlier_code: i64   = 0;
mut G_what: i64           = 0;
mut G_where: i64          = 0;
mut G_insert: i64         = 0;
mut G_remove: i64         = 0;
mut G_why: i64            = 0;
mut G_fix: i64            = 0;
mut G_try: i64            = 0;
mut G_reason: i64         = 0;
mut G_origin: i64         = 0;
mut G_edits: i64          = 0; // ZORK_MAX_EDITS records of 4 fields
mut G_nedits: i64         = 0;

export func zork_note[text_text: cstr] {
    expr text  = cstr_addr[text_text];
    set G_note = text;
}

export func zork_because[text: i64] {
    set G_because = text;
}

// what the declaration the report is about is, in English (zork/sigdecl):
// the `= decl:` row
export func zork_decl[text: i64] {
    set G_decl = text;
}

export func ctx_diag_decl[] return[cstr] {
    return cstr_at[G_decl];
}

export func zork_ref[section_text: cstr] {
    expr section = cstr_addr[section_text];
    set G_ref    = section;
}

export func zork_symbol[p_text: cstr, n: i64] {
    expr p        = cstr_addr[p_text];
    set G_sym     = p;
    set G_sym_len = n;
}

export func zork_expected[text_text: cstr] {
    expr text      = cstr_addr[text_text];
    set G_expected = text;
}

export func zork_actual[text_text: cstr] {
    expr text    = cstr_addr[text_text];
    set G_actual = text;
}

// the name a `= fix:` template suggests writing (unquoted, unlike symbol)
export func zork_suggestion[p: i64, n: i64] {
    set G_suggestion     = p;
    set G_suggestion_len = n;
}

// the module alias or path a suggested name lives in
export func zork_module[p: i64, n: i64] {
    set G_module     = p;
    set G_module_len = n;
}

export func zork_what[text_text: cstr] {
    expr text  = cstr_addr[text_text];
    set G_what = text;
}

export func zork_where[text: i64] {
    set G_where = text;
}

export func ctx_diag_where[] return[i64] {
    return G_where;
}

export func zork_insert[text_text: cstr] {
    expr text    = cstr_addr[text_text];
    set G_insert = text;
}

export func zork_remove[text: i64] {
    set G_remove = text;
}

export func zork_why[text_text: cstr] {
    expr text = cstr_addr[text_text];
    set G_why = text;
}

export func zork_fix[text_text: cstr] {
    expr text = cstr_addr[text_text];
    set G_fix = text;
}

export func zork_try[text: i64] {
    set G_try = text;
}

// the short reason key under the code (templates are chosen by code + reason)
export func zork_reason[text_text: cstr] {
    expr text    = cstr_addr[text_text];
    set G_reason = text;
}

// the phase that is reporting; 0 means "the phase of the code's letter"
export func zork_origin[phase: i64] {
    set G_origin = phase;
}

func zedit_get[i: i64, k: i64] return[i64] {
    @unsafe {
        return deref[bitcast[G_edits +% (i *% 4 +% k) *% 8, rawptr], i64];
    };
}

func zedit_put[i: i64, k: i64, v: i64] {
    @unsafe {
        set deref[bitcast[G_edits +% (i *% 4 +% k) *% 8, rawptr], i64] = v;
    };
}

// add a span edit to the frame: replace [start, end) with text
// (start == end inserts). applicability is 0 machine, 1 maybe, 2 placeholder.
export func zork_edit[start: i64, end: i64, text_text: cstr, applicability: i64] {
    expr text = cstr_addr[text_text];
    if[G_edits == 0] {
        fe_perm_begin[];
        set G_edits = fe_alloc[ZORK_MAX_EDITS *% 4 *% 8];
        fe_perm_end[];
    };
    if[G_nedits >= ZORK_MAX_EDITS] {
        return;
    };
    expr i = G_nedits;
    zedit_put[i, 0, start];
    zedit_put[i, 1, end];
    zedit_put[i, 2, text];
    zedit_put[i, 3, applicability];
    set G_nedits = i +% 1;
}

export func ctx_diag_why[] return[i64] {
    return G_why;
}

export func ctx_diag_fix[] return[i64] {
    return G_fix;
}

export func ctx_diag_try[] return[i64] {
    return G_try;
}

export func ctx_diag_reason[] return[i64] {
    return G_reason;
}

export func ctx_diag_origin[] return[i64] {
    return G_origin;
}

export func ctx_diag_edit_count[] return[i64] {
    return G_nedits;
}

export func ctx_diag_edit_start[i: i64] return[i64] {
    if[i < 0 || i >= G_nedits] {
        return 0;
    };
    return zedit_get[i, 0];
}

export func ctx_diag_edit_end[i: i64] return[i64] {
    if[i < 0 || i >= G_nedits] {
        return 0;
    };
    return zedit_get[i, 1];
}

export func ctx_diag_edit_text[i: i64] return[cstr] {
    if[i < 0 || i >= G_nedits] {
        return cstr_at[0];
    };
    return cstr_at[zedit_get[i, 2]];
}

export func ctx_diag_edit_applicability[i: i64] return[i64] {
    if[i < 0 || i >= G_nedits] {
        return ZORK_EDIT_PLACEHOLDER;
    };
    return zedit_get[i, 3];
}

export func ctx_diag_insert[] return[i64] {
    return G_insert;
}

export func ctx_diag_remove[] return[i64] {
    return G_remove;
}

export func ctx_diag_note[] return[cstr] {
    return cstr_at[G_note];
}

export func ctx_diag_because[] return[cstr] {
    return cstr_at[G_because];
}

export func ctx_diag_ref[] return[i64] {
    return G_ref;
}

export func ctx_diag_symbol[] return[i64] {
    return G_sym;
}

export func ctx_diag_symbol_len[] return[i64] {
    return G_sym_len;
}

export func ctx_diag_expected[] return[i64] {
    return G_expected;
}

export func ctx_diag_actual[] return[i64] {
    return G_actual;
}

export func ctx_diag_suggestion[] return[i64] {
    return G_suggestion;
}

export func ctx_diag_suggestion_len[] return[i64] {
    return G_suggestion_len;
}

export func ctx_diag_module[] return[i64] {
    return G_module;
}

export func ctx_diag_module_len[] return[i64] {
    return G_module_len;
}

export func zork_callee[p: i64, n: i64] {
    set G_callee     = p;
    set G_callee_len = n;
}

export func zork_param[p: i64, n: i64] {
    set G_param     = p;
    set G_param_len = n;
}

export func zork_verb[text: i64] {
    set G_verb = text;
}

export func zork_role[text: i64] {
    set G_role = text;
}

export func ctx_diag_callee[] return[i64] {
    return G_callee;
}

export func ctx_diag_callee_len[] return[i64] {
    return G_callee_len;
}

export func ctx_diag_param[] return[i64] {
    return G_param;
}

export func ctx_diag_param_len[] return[i64] {
    return G_param_len;
}

export func ctx_diag_verb[] return[i64] {
    return G_verb;
}

export func zork_choices[text: i64] {
    set G_choices = text;
}

export func zork_earlier[line: i64, code: i64] {
    set G_earlier      = line;
    set G_earlier_code = code;
}

export func ctx_diag_earlier[] return[i64] {
    return G_earlier;
}

export func ctx_diag_earlier_code[] return[i64] {
    return G_earlier_code;
}

export func zork_line[n: i64] {
    set G_line = n;
}

export func ctx_diag_line[] return[i64] {
    return G_line;
}

export func ctx_diag_choices[] return[i64] {
    return G_choices;
}

export func ctx_diag_role[] return[i64] {
    return G_role;
}

export func ctx_diag_what[] return[i64] {
    return G_what;
}

export func ctx_diag_clear[] {
    set G_note           = 0;
    set G_because        = 0;
    set G_decl           = 0;
    set G_ref            = 0;
    set G_sym            = 0;
    set G_sym_len        = 0;
    set G_expected       = 0;
    set G_actual         = 0;
    set G_suggestion     = 0;
    set G_suggestion_len = 0;
    set G_module         = 0;
    set G_module_len     = 0;
    set G_callee         = 0;
    set G_callee_len     = 0;
    set G_param          = 0;
    set G_param_len      = 0;
    set G_verb           = 0;
    set G_role           = 0;
    set G_choices        = 0;
    set G_line           = 0;
    set G_earlier        = 0;
    set G_earlier_code   = 0;
    set G_what           = 0;
    set G_where          = 0;
    set G_insert         = 0;
    set G_remove         = 0;
    set G_why            = 0;
    set G_fix            = 0;
    set G_try            = 0;
    set G_reason         = 0;
    set G_origin         = 0;
    set G_nedits         = 0;
}
