/*
 * std/zork — Zork, Sigma's diagnostic protocol, as a library (book 23.21).
 *
 *   zork/report   Report, error, warning, from_error, attach_*, boundary, fail, report, errors, warnings, finish:
 *                 Zork reports from a running program, in the compiler's layout
 *   zork/catalog  the built-in codes, explanations and idioms as @zork
 *                 declarations (the compiler embeds them; see sigma/zork)
 *
 * The compile-time side is the language itself: `@zork domain/code/explain/
 * idiom/deprecated/misuse[...]` declarations and the `@zork[...]` raise.
 */

mode[functional];

export use[
    Report,
    attach_fix,
    attach_note,
    attach_note_with,
    attach_why,
    boundary,
    error,
    errors,
    fail,
    finish,
    fix,
    from_error,
    note,
    render,
    report,
    warning,
    warnings,
    why,
    from std::zork::report
];
