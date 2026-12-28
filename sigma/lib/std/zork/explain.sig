/*
 * std/zork/explain — how Zork explains each code: why it is wrong, what to do
 *
 * zork/registry/explain.reg — explanation templates (book 23.14).
 *
 * One template per line:  CODE  [REASON]  KIND  TEXT
 *
 *   REASON a short key the reporter sets with zork_reason; when present, only
 *          templates with that key are used for the report
 *   KIND   why   what is wrong, in one plain sentence (the `= why:` row)
 *          fix   what to do about it                 (the `= fix:` row)
 *          `fix -` says there is no fix for this reason: no fix row is printed
 *
 * Keep each sentence short: it is read next to the source line, not instead of
 * it. A code may have several templates of a kind. Of those that can be
 * filled, the one that fills the most context slots is used (file order breaks
 * a tie); end with one that needs no context field.
 *   step   one step of a fix: the fillable steps join, "First A, then B."
 *   fact   one clause of a why: clauses about one name share it
 *   see    a `= see:` row, when an earlier report named the same symbol
 *
 * Slots:
 *   {&word}          a lexicon word        {&word:pl}    plural noun
 *   {&word:past}     past tense            {&word:part}  past participle
 *   {&word:ing}      present participle    {&word:3s}    third person singular
 *   {symbol}         the context symbol, quoted: 'x'
 *   {expected}       the expected type or token
 *   {actual}         the actual type or token
 *   {what}           what the error is about (field, binding, module, ...)
 *   {where}          the construct the error is in: "the parameter list of the function 'f'"
 *   {insert}         parser: what the fix adds, with where ("',' before '2'")
 *   {remove}         parser: what the fix deletes or replaces
 *   {callee}         the function a call is to, quoted: 'fill'
 *   {param}          the parameter an argument is for, quoted: 'dst'
 *   {verb}           the call's verb phrase from @zork frame: fill a buffer
 *   {verb:ing}       ... with its first word inflected: filling a buffer
 *   {role}           the parameter's role from @zork frame: the buffer to fill
 *   {choices}        the names in scope that would fit, quoted: 'buf' or 'out'
 *   {expected:noun}  the type's noun from @zork noun (std/zork/nouns.sig): byte slice
 *   {actual:gloss}   the type's gloss: read-only text
 *   {&be@actual}     a verb agreeing with a slot (is / are); {&be@actual:past} was / were
 *   {the SLOT}       SLOT with "the" before it
 *   {a SLOT}         SLOT with "a" or "an" before it: {a &variable}
 *   [ ... ]          optional: left out when a field inside it is not known
 *   [ A ][ B ]       adjacent groups are alternatives: the first that can be
 *                    filled is used ("[{symbol}][This {&binding}] was moved")
 *
 * The engine capitalizes the first letter and ends the sentence with a full stop.
 * Blank lines and lines starting with # are ignored. Checked by tools/zork/checkreg.sigs.
 *
 * ── linker (domain K, book appendix A.10) ─────────────────────────────
 *
 * The compiler embeds this file (sigma/zork/registry.sig, book 23.21), so it
 * is the single source of this data; a library declares its own the same way.
 */

mode[functional];

@zork explain["K001", why, "In {where}, {symbol} is a second strong definition of the same name."];
@zork explain["K001", why, "Two inputs define the same strong symbol."];
@zork explain["K001", fix, "Keep one definition: make the others weak, or drop a duplicate input."];
@zork explain["K001", fix, "A symbol needs one strong definition across the whole link."];

@zork explain["K002", why, "In {where}, {symbol} is used but no input defines it."];
@zork explain["K002", why, "A symbol the program uses has no definition in the link."];
@zork explain["K002", fix, "Add the object or archive that defines {symbol} to the link."];
@zork explain["K002", fix, "Add the defining module to the build's link step, or fix the name."];

@zork explain["K006", why, "In {where}, the value for {symbol} does not fit the relocation."];
@zork explain["K006", why, "A relocation needs more room than its field has."];
@zork explain["K006", fix, "Move the code or data closer, or use a wider relocation."];
@zork explain["K006", fix, "The target's relocation has a fixed field size; shorten the distance."];

// ── lexer ──────────────────────────────────────────────────────────────

@zork explain[
    "L002",
    why,
    "In {where}, this {&string} {&literal} has no closing double quote before the {&end} of the line.",
];
@zork explain["L002", why, "This {&string} {&literal} has no closing double quote before the {&end} of the line."];
@zork explain["L002", fix, "{&add} the closing \" (a {&string} cannot span lines)."];

@zork explain["L003", why, "In {where}, this block {&comment} is never {&close:part}."];
@zork explain["L003", why, "This block {&comment} is never {&close:part}."];
@zork explain["L003", fix, "{&add} */ to {&end} it (block {&comment:pl} nest, so each /* {&need:3s} its own */)."];

@zork explain["L004", why, "In {where}, [{symbol} is not][this {&character} is not] part of any Sigma token."];
@zork explain["L004", why, "[{symbol} is not][This {&character} is not] part of any Sigma token."];
@zork explain["L004", fix, "{&remove} it, or put it inside a {&string} or {&comment}."];

@zork explain["L005", why, "[In {where}, {symbol} is not an {&escape} Sigma {&know:3s}.]"];
@zork explain["L005", why, "[{symbol} is not an {&escape} Sigma {&know:3s}.]"];
@zork explain["L005", why, "This {&escape} is not one Sigma {&know:3s}."];
@zork explain[
    "L005",
    fix,
    "{&write} {remove} as {insert} if you mean a backslash, or {&use} an {&escape} the book {&list:3s}.",
];
@zork explain["L005", fix, "{&write} a backslash as \\\\, or {&use} one of the {&escape:pl} the book {&list:3s}."];

@zork explain["L007", why, "[In {where}, {symbol} {&start:3s} like a {&number} but {&run:3s} into {&letter:pl}.]"];
@zork explain["L007", why, "[{symbol} {&start:3s} like a {&number} but {&run:3s} into {&letter:pl}.]"];
@zork explain["L007", why, "A {&number} {&run:3s} into {&letter:pl} here."];
@zork explain["L007", fix, "A {&name} cannot start with a {&digit}; to give a {&number} a {&type}, {&use} as."];

@zork explain["L008", why, "In {where}, [{symbol} has][this {&number} has] more than one decimal {&point}."];
@zork explain["L008", why, "[{symbol} has][This {&number} has] more than one decimal {&point}."];
@zork explain["L008", fix, "{&remove} the extra {&point}; for a {&range}, {&write} two dots in a row (1..5)."];

@zork explain[
    "L009",
    why,
    "In {where}, [{symbol} has][this {&number} has] no [{expected} ]{&digit:pl} after its prefix.",
];
@zork explain["L009", why, "[{symbol} has][This {&number} has] no [{expected} ]{&digit:pl} after its prefix."];
@zork explain["L009", fix, "Write at least one digit after the prefix, as in 0x0."];

@zork explain["L010", why, "[In {where}, {what}.]"];
@zork explain["L010", why, "[{what}.]"];
@zork explain["L010", why, "This {&number} has a {&digit} its radix does not have."];
@zork explain["L010", fix, "[{expected} literals use only {actual}.]"];

@zork explain["L011", why, "[In {where}, {symbol} has {what}.]"];
@zork explain["L011", why, "[{symbol} has {what}.]"];
@zork explain["L011", why, "A {&digit} separator is misplaced here."];
@zork explain["L011", fix, "Put _ only between two {&digit:pl} (1_000) or right after a radix prefix (0x_FF)."];

@zork explain["L012", why, "[In {where}, {symbol} has {what}.]"];
@zork explain["L012", why, "[{symbol} has {what}.]"];
@zork explain["L012", why, "This exponent has no {&digit:pl}."];
@zork explain["L012", fix, "Write the exponent's {&digit:pl}, as in 1e3 or 1.5e-3."];

@zork explain["L013", why, "[In {where}, {a what} {&literal} holds exactly one {what}, but this one holds {actual}.]"];
@zork explain["L013", why, "[{a what} {&literal} holds exactly one {what}, but this one holds {actual}.]"];
@zork explain["L013", why, "A {&character} {&literal} holds exactly one {&character}."];
@zork explain["L013", fix, "For text of several {&character:pl}, use a {&string} {&literal} (\"...\")."];

@zork explain["L014", why, "[In {where}, the byte is {what}.]"];
@zork explain["L014", why, "[The byte is {what}.]"];
@zork explain["L014", why, "This byte is not valid UTF-8."];
@zork explain["L014", fix, "Save the {&file} as UTF-8."];

@zork explain[
    "L015",
    why,
    "In {where}, a backslash cannot {&end} a line inside a {&literal}: Sigma has no line continuation.",
];
@zork explain["L015", why, "Sigma has no line continuation, so a backslash cannot {&end} a line inside a {&literal}."];
@zork explain["L015", fix, "Close the {&string} on this line, or {&use} a \"\"\" {&string}, which may span lines."];

@zork explain["L016", why, "[In {where}, {symbol} {what}.]"];
@zork explain["L016", why, "[{symbol} {what}.]"];
@zork explain["L016", why, "[{symbol} is not a letter, digit or _, so it cannot {&be} part of a {&name}.]"];
@zork explain["L016", why, "This {&character} cannot {&be} part of a {&name}."];
@zork explain["L016", fix, "{&remove} it, or put it inside a {&string} or {&comment}."];

@zork explain[
    "L017",
    why,
    "[In {where}, {what} shows as nothing or as a plain space, so the {&code} looks different from what it is.]",
];
@zork explain[
    "L017",
    why,
    "[{what} shows as nothing or as a plain space, so the {&code} looks different from what it is.]",
];
@zork explain["L017", why, "This {&character} makes the {&code} look different from what it is."];
@zork explain["L017", fix, "Delete it and type what you meant (an ordinary space, or nothing)."];

// ── parser ─────────────────────────────────────────────────────────────

@zork explain["P001", why, "In {where}, the parser {&expect:past} {expected}, but {&find:past} {actual}."];
@zork explain["P001", why, "The parser {&expect:past} {expected} here, but {&find:past} {actual}."];
@zork explain["P001", why, "This {&code} does not {&fit} the {&statement} around it."];
@zork explain["P001", why, "In {where}, this syntax is missing a token here.", "fix-add"];
@zork explain["P001", why, "This syntax is missing a token here.", "fix-add"];
@zork explain["P001", fix, "Add {insert}.", "fix-add"];
@zork explain["P001", fix, "Add what the surrounding syntax needs.", "fix-add"];
@zork explain["P001", why, "In {where}, there is an extra token here.", "fix-remove"];
@zork explain["P001", why, "There is an extra token here.", "fix-remove"];
@zork explain["P001", fix, "Delete {remove}.", "fix-remove"];
@zork explain["P001", fix, "Delete the extra token.", "fix-remove"];
@zork explain["P001", why, "In {where}, this token does not fit here.", "fix-replace"];
@zork explain["P001", why, "This token does not fit here.", "fix-replace"];
@zork explain["P001", fix, "Replace {remove} with {insert}.", "fix-replace"];
@zork explain["P001", fix, "Replace it with the token the syntax needs.", "fix-replace"];
@zork explain["P001", why, "In {where}, this code does not fit the syntax around it.", "general"];
@zork explain["P001", why, "This code does not fit the syntax around it.", "general"];
@zork explain["P001", fix, "Look at the code just before this point.", "general"];

// a token after a finished expression that no ';' could fix (book 28.7):
// the parser picks the reason key, the words stay here
@zork explain[
    "P001",
    why,
    "The expression ends before this '(': Sigma calls a function with square brackets.",
    "expr-complete-paren",
];
@zork explain["P001", fix, "Write f\\[x\\] instead of f(x).", "expr-complete-paren"];
@zork explain[
    "P001",
    why,
    "The expression ends before this brace: Sigma builds a store value with brackets, not braces.",
    "expr-complete-brace",
];
@zork explain[
    "P001",
    fix,
    "Write Name\\[a, b\\] to construct it, or end the statement with ';' if a block follows.",
    "expr-complete-brace",
];
@zork explain["P001", why, "This ')' closes nothing: Sigma groups and calls with square brackets.", "stray-paren"];
@zork explain["P001", fix, "Remove the ')', or use '\\[' and '\\]'.", "stray-paren"];
@zork explain["P001", why, "A ':' cannot follow a finished expression here.", "stray-colon"];
@zork explain["P001", fix, "A type annotation goes after the name: expr x: T = v;", "stray-colon"];
@zork explain["P001", why, "Two values in a row need an operator between them.", "adjacent-values"];
@zork explain[
    "P001",
    fix,
    "Join them with an operator (++ joins strings), or split the statement with ';'.",
    "adjacent-values",
];
@zork explain["P001", why, "An assignment needs set, and a new name needs expr.", "assign-without-set"];
@zork explain[
    "P001",
    fix,
    "Write 'set' to change a mut binding, or 'mut' to declare a new name.",
    "assign-without-set",
];
@zork explain["P001", why, "A mutable binding is declared with mut alone; expr declares an immutable one.", "mut-expr"];
@zork explain["P001", fix, "Drop 'expr' after 'mut'.", "mut-expr"];

@zork explain["P002", why, "The {&file} {&end:3s} in {where}[, before {expected}]."];
@zork explain["P002", why, "The {&file} {&end:3s} while a {&block} or {&declaration} is {&still} {&open}."];
@zork explain["P002", fix, "Delete {remove}, or add the declaration it belongs to."];
@zork explain["P002", fix, "Add {insert}."];
@zork explain["P002", fix, "Look for a {&missing} closing {&bracket} or {&brace} above this point."];

@zork explain["P003", why, "Nothing {&close:3s} it, so {where} never {&end:3s}."];
@zork explain["P003", why, "An opening {&bracket} or {&brace} is never {&close:part}."];
@zork explain["P003", fix, "Add {insert}."];
@zork explain["P003", fix, "Add the matching closing {&bracket} or {&brace}."];

@zork explain["P036", why, "[{symbol} is][This is] {a &reserved} {&keyword}, so it cannot {&name} a {&value}."];
@zork explain["P036", fix, "Pick {&another} {&name}."];

// ── semantic ───────────────────────────────────────────────────────────

@zork explain["S004", why, "In {where}, one {&operand} is {expected} and the other is {actual}."];
@zork explain["S004", why, "One {&operand} is {expected} and the other is {actual}."];
@zork explain["S004", why, "{where} is {actual}, which does not {&fit} there."];
@zork explain["S004", why, "This {&value} is {actual}, which does not {&fit} here."];
@zork explain["S004", why, "The {&operand:pl} of this operator have different {&type:pl}."];
@zork explain["S004", fix, "{&convert} one {&side} with as."];

@zork explain[
    "S005",
    why,
    "The {&binding} is {&declare:part} as {a expected:noun}, but its first {&value} {&be@actual} {a actual:noun}.",
];
@zork explain["S005", why, "The {&binding} is {&declare:part} as {expected}, but its first {&value} is {actual}."];
@zork explain["S005", why, "The first {&value} does not fit the {&type} the {&binding} is {&declare:part} with."];
@zork explain["S005", fix, "{&convert} the {&value} with as, or {&change} the {&declaration}."];

@zork explain["S006", why, "In {where}, this binding has neither a type nor an initializer.", "binding-no-init"];
@zork explain["S006", why, "This binding has neither a type nor an initializer.", "binding-no-init"];
@zork explain["S006", fix, "Write a type after ':' or a value after '='.", "binding-no-init"];
@zork explain["S006", why, "In {where}, this expression has no value to bind.", "bind-no-value"];
@zork explain["S006", why, "This expression has no value to bind.", "bind-no-value"];
@zork explain["S006", fix, "Bind a real value, not a type, module or void expression.", "bind-no-value"];
@zork explain["S006", why, "In {where}, this global has neither a type nor an initializer.", "global-no-type"];
@zork explain["S006", why, "This global has neither a type nor an initializer.", "global-no-type"];
@zork explain["S006", fix, "Give the global a type after ':' or a value after '='.", "global-no-type"];
@zork explain["S006", why, "In {where}, addr[] needs a place to take the address of.", "addr-not-place"];
@zork explain["S006", why, "addr[] needs a place to take the address of.", "addr-not-place"];
@zork explain["S006", fix, "Pass a variable, field or element to addr[].", "addr-not-place"];
@zork explain["S006", why, "In {where}, deref[] needs a pointer.", "deref-not-pointer"];
@zork explain["S006", why, "deref[] needs a pointer.", "deref-not-pointer"];
@zork explain["S006", fix, "Dereference a ptr[T] or rawptr, or use addr[] to take an address.", "deref-not-pointer"];
@zork explain["S006", why, "In {where}, an empty array literal has no element type here.", "empty-array"];
@zork explain["S006", why, "An empty array literal has no element type here.", "empty-array"];
@zork explain[
    "S006",
    fix,
    "Write the element type and length on the binding, such as an array of i64 with length 0.",
    "empty-array",
];
@zork explain["S006", why, "In {where}, this expression is not supported yet.", "unsupported-expression"];
@zork explain["S006", why, "This expression is not supported yet.", "unsupported-expression"];
@zork explain["S006", fix, "-", "unsupported-expression"];
@zork explain["S006", why, "In {where}, these types cannot be converted with as.", "convert-impossible"];
@zork explain["S006", why, "These types cannot be converted with as.", "convert-impossible"];
@zork explain[
    "S006",
    fix,
    "Check the source and target types; as converts compatible representations.",
    "convert-impossible",
];
@zork explain["S006", why, "An enum backing type must be a supported integer type.", "enum-backing"];
@zork explain["S006", fix, "Use i8/u8, i16/u16, i32/u32, or i64/u64.", "enum-backing"];
@zork explain[
    "S006",
    why,
    "An enum discriminant must be an integer constant known at compile time.",
    "enum-disc-value",
];
@zork explain["S006", fix, "Write an integer literal or a const integer expression.", "enum-disc-value"];
@zork explain["S006", why, "This enum discriminant does not fit its backing type's range.", "enum-disc-range"];
@zork explain["S006", fix, "Use a wider backing type, or an explicit value inside its range.", "enum-disc-range"];
@zork explain["S006", why, "The compiler could not construct this enum's variant metadata.", "enum-metadata"];
@zork explain["S006", fix, "-", "enum-metadata"];
@zork explain["S006", why, "A variant is a value; only its enum is a type.", "variant-not-type"];
@zork explain["S006", fix, "Name the enum type, not one of its variants.", "variant-not-type"];
@zork explain["S006", why, "array needs an element type and a length.", "array-type-args"];
@zork explain["S006", fix, "Write the element type and length after array, as i64 with length 4.", "array-type-args"];
@zork explain["S006", why, "main has a fixed entry-point signature.", "main-signature"];
@zork explain[
    "S006",
    fix,
    "Use main with no args returning i64 or nothing, or main with argc: i64 and argv (a cstr pointer).",
    "main-signature",
];
@zork explain["S006", why, "A parameter is written name: Type.", "param-form"];
@zork explain["S006", fix, "Name the parameter and give it a type, as x: i64.", "param-form"];
@zork explain["S006", why, "take and swap need a place they can read and write.", "place-required"];
@zork explain["S006", fix, "Pass a variable, field, element, or deref target.", "place-required"];
@zork explain["S006", why, "Ok and Err need a known Result type.", "result-context"];
@zork explain["S006", fix, "Annotate the binding or the function's return type with a Result type.", "result-context"];
@zork explain[
    "S006",
    why,
    "This operation is unsafe and must be inside an unsafe function or block.",
    "unsafe-context",
];
@zork explain["S006", fix, "Wrap it in an unsafe block or mark the enclosing function unsafe.", "unsafe-context"];
@zork explain["S006", why, "This value is not a member of the function's meta return type.", "meta-return"];
@zork explain["S006", fix, "Return a member of the meta type, or widen the return type.", "meta-return"];
@zork explain[
    "S006",
    why,
    "A program has one zork handler, declared as op handle with self: Handler and e: Error.",
    "zork-handler",
];
@zork explain["S006", fix, "Keep one handler and declare it with that signature.", "zork-handler"];
@zork explain["S006", why, "This pattern's type does not match the value or slot it matches.", "pattern-mismatch"];
@zork explain["S006", fix, "Use a pattern of the value's type.", "pattern-mismatch"];
@zork explain["S006", why, "A tuple pattern needs one element per tuple slot.", "tuple-pattern-arity"];
@zork explain["S006", fix, "Write one pattern for each tuple element.", "tuple-pattern-arity"];
@zork explain["S006", why, "A payload binding must be a name or _.", "payload-binding"];
@zork explain["S006", fix, "Write a name or _ after =>.", "payload-binding"];
@zork explain["S006", why, "Every match arm must produce a value, but this arm is a statement.", "match-arm-no-value"];
@zork explain["S006", fix, "Write the value as the arm's expression, or remove the arm.", "match-arm-no-value"];
@zork explain["S006", why, "A bitfield has no address.", "bitfield-address"];
@zork explain["S006", fix, "Read or assign the bitfield by name.", "bitfield-address"];
@zork explain["S006", why, "This construct is not supported yet.", "unsupported"];
@zork explain["S006", fix, "-", "unsupported"];
@zork explain[
    "S006",
    why,
    "A closure converts to func only with no captures and matching signatures.",
    "closure-signature",
];
@zork explain["S006", fix, "Use a closure with no captures and the target func signature.", "closure-signature"];
@zork explain["S006", why, "bitcast needs scalar types of the same size.", "bitcast-size"];
@zork explain["S006", fix, "Use same-size scalars, or convert with as first.", "bitcast-size"];
@zork explain["S006", why, "This operation needs a ptr[T].", "pointer-required"];
@zork explain["S006", fix, "Pass a pointer (ptr), such as the result of taking an address.", "pointer-required"];
@zork explain["S006", why, "A catch arm must produce a value; a guard statement does not.", "catch-arm-no-value"];
@zork explain["S006", fix, "Write the value as an expression after =>.", "catch-arm-no-value"];
@zork explain["S006", why, "A top-level comptime block holds only declarations, not statements.", "comptime-block"];
@zork explain["S006", fix, "Move statements into a function or a generator.", "comptime-block"];
@zork explain[
    "S006",
    why,
    "@make_store / @make_enum build a comptime type from a compile-time tuple.",
    "comptime-construction",
];
@zork explain["S006", fix, "Write @make_store or @make_enum with a tuple.", "comptime-construction"];
@zork explain["S006", why, "This @make_store / @make_enum member has the wrong form.", "comptime-member"];
@zork explain["S006", fix, "Write fields as (\"name\", Type) pairs and variants as quoted names.", "comptime-member"];
@zork explain["S006", why, "@syntax must name a declaration in scope.", "syntax-target"];
@zork explain["S006", fix, "Pass the name of a declaration such as a function or type.", "syntax-target"];
@zork explain["S006", why, "add_attribute takes a compiler attribute.", "attribute-arg"];
@zork explain["S006", fix, "Pass an attribute such as pure, readonly, isolated, or unchecked.", "attribute-arg"];
@zork explain["S006", why, "@embedFile takes a string literal path.", "embed-path"];
@zork explain["S006", fix, "Pass a quoted file path relative to the module.", "embed-path"];
@zork explain["S006", why, "grad is written with a formula, wrt, and a variable.", "grad-form"];
@zork explain["S006", fix, "Write grad with a formula, wrt, and a variable, as in grad of f wrt x.", "grad-form"];
@zork explain["S006", why, "A sym formula holds numbers, variables, + - * / ^, and grad.", "sym-formula"];
@zork explain["S006", fix, "Remove or rewrite the unsupported part of the formula.", "sym-formula"];
@zork explain["S006", why, "grad needs a constant integer exponent.", "grad-exponent"];
@zork explain["S006", fix, "Use an integer literal exponent in the formula.", "grad-exponent"];
@zork explain["S006", why, "A foreign global must declare its type.", "foreign-global-type"];
@zork explain["S006", fix, "Write the global's type after ':'.", "foreign-global-type"];
@zork explain["S006", why, "A timeline is declared in the root module.", "timeline-placement"];
@zork explain["S006", fix, "Move the timeline declaration to the root module.", "timeline-placement"];
@zork explain["S006", why, "A hook targets main, a timeline entry, or another hook.", "hook-target"];
@zork explain["S006", fix, "Point the hook at a step of the execution graph.", "hook-target"];
@zork explain[
    "S006",
    why,
    "A hook names the function it runs around, and that function takes no parameters.",
    "hook-signature",
];
@zork explain["S006", fix, "Write the hook with a function name and no parameters.", "hook-signature"];
@zork explain["S006", why, "A sym binding needs a formula.", "sym-binding"];
@zork explain["S006", fix, "Write '= formula' after the sym binding.", "sym-binding"];
@zork explain["S006", why, "io.in / io.scan read into a place, not a slice or text value.", "scan-into-non-place"];
@zork explain["S006", fix, "Pass a variable, field, or element; read text with io::readln.", "scan-into-non-place"];
@zork explain["S006", why, "Variance is covariant, contravariant, or mixed.", "variance"];
@zork explain["S006", fix, "Write one of those three keywords.", "variance"];
@zork explain["S006", why, "tensor needs dims and its rank must match the number of dims.", "tensor-shape"];
@zork explain["S006", fix, "Write dims with one entry per rank.", "tensor-shape"];
@zork explain["S006", why, "A module mode is classic, mixed, or functional.", "module-mode"];
@zork explain["S006", fix, "Write one of those three modes.", "module-mode"];
@zork explain["S006", why, "A bare return is only allowed in a function returning nothing.", "return-in-void"];
@zork explain["S006", fix, "Return a value of the function's type, or remove 'return;'.", "return-in-void"];
@zork explain["S006", why, "This type belongs to no meta-type family.", "meta-family"];
@zork explain["S006", fix, "Use a concrete type that belongs to the declared meta type.", "meta-family"];
@zork explain["S006", why, "{where} is {actual}, but {expected} is {&expect:part}."];
@zork explain["S006", why, "This {&value} is {actual}, but {expected} is {&expect:part} here."];
@zork explain["S006", why, "This {&value} is {actual}, which does not {&fit} here."];
@zork explain["S006", why, "This {&value} does not have the {&type} this place {&need:3s}."];

@zork explain[
    "S007",
    why,
    "To {verb}, {callee} {&need@callee} {a expected:noun} as {role}, but this is {a actual:noun}.",
    "arg-type",
];
@zork explain[
    "S007",
    why,
    "{callee} {&need@callee} {a expected:noun} for {param}, but this {&argument} {&be@actual} {a actual:noun}[, which {&be@actual} {actual:gloss}].",
    "arg-type",
];
@zork explain["S007", why, "{where} is {actual}, but the parameter takes {expected}.", "arg-type"];
@zork explain["S007", why, "This argument has the wrong type for its parameter.", "arg-type"];
@zork explain[
    "S007",
    fix,
    "Pass '{suggestion}', the only {expected:noun} in scope, or convert this with as.",
    "arg-type",
];
@zork explain["S007", fix, "Did you mean {choices}? Each is {a expected:noun}.", "arg-type"];
@zork explain["S007", fix, "Convert the argument with as, or change the parameter type.", "arg-type"];
@zork explain["S007", why, "In {where}, swap needs two places of the same type.", "swap-type"];
@zork explain["S007", why, "swap needs two places of the same type.", "swap-type"];
@zork explain["S007", fix, "Swap a value of the place's type, or convert it first.", "swap-type"];
@zork explain["S007", why, "In {where}, io.out got a value of the wrong type for this format.", "io-out-type"];
@zork explain["S007", why, "io.out got a value of the wrong type for this format.", "io-out-type"];
@zork explain["S007", fix, "Convert the value with as to the type the format expects.", "io-out-type"];
@zork explain["S007", why, "In {where}, this array element has a different type from the first.", "array-element"];
@zork explain["S007", why, "This array element has a different type from the first.", "array-element"];
@zork explain["S007", fix, "Make every element the same type, or convert them with as.", "array-element"];
@zork explain["S007", why, "In {where}, this array literal has the wrong number of elements.", "array-count"];
@zork explain["S007", why, "This array literal has the wrong number of elements.", "array-count"];
@zork explain["S007", fix, "Write exactly the number of elements the array type asks for.", "array-count"];
@zork explain["S007", why, "In {where}, this variant payload has the wrong type.", "match-payload"];
@zork explain["S007", why, "This variant payload has the wrong type.", "match-payload"];
@zork explain["S007", fix, "Pass a payload of the variant's declared type.", "match-payload"];
@zork explain["S007", why, "In {where}, @fieldNames needs a store type, not a value.", "fieldnames-store"];
@zork explain["S007", why, "@fieldNames needs a store type, not a value.", "fieldnames-store"];
@zork explain["S007", fix, "Pass a store type, as @fieldNames[S].", "fieldnames-store"];
@zork explain["S007", why, "In {where}, @minVal and @maxVal need an integer, bool or char type.", "minmax-int"];
@zork explain["S007", why, "@minVal and @maxVal need an integer, bool or char type.", "minmax-int"];
@zork explain["S007", fix, "Pass an integer type, bool or char.", "minmax-int"];
@zork explain["S007", why, "@hasOp needs a type and an op name in quotes.", "hasop-args"];
@zork explain["S007", fix, "Write @hasOp[T, \"name\"].", "hasop-args"];
@zork explain["S007", why, "@tagName reads the variant of an enum, errset or union value.", "tagname-union"];
@zork explain["S007", fix, "Pass one enum, errset or union value.", "tagname-union"];
@zork explain["S007", why, "{where} is {actual}, but the {&parameter} {&take:3s} {expected}."];
@zork explain["S007", why, "This {&argument} is {actual}, but the {&parameter} {&take:3s} {expected}."];
@zork explain["S007", why, "This {&argument} does not {&fit} its {&parameter}."];

@zork explain[
    "S008",
    why,
    "The {&call} {&pass:3s} a different number of {&argument:pl} than the {&function} {&take:3s}.",
];
@zork explain["S008", why, "To {verb}, {callee} also {&need@callee} {a expected:noun} as {role}.", "arity-missing"];
@zork explain["S008", why, "{callee} also {&need@callee} {a expected:noun} for {param}.", "arity-missing"];
@zork explain["S008", why, "This {&call} leaves out an {&argument} the {&function} {&need:3s}.", "arity-missing"];
@zork explain[
    "S008",
    fix,
    "Pass '{suggestion}' for {param}: it is the only {expected:noun} in scope.",
    "arity-missing",
];
@zork explain["S008", fix, "Add {a expected:noun} for {param}[ ({role})] after the last {&argument}.", "arity-missing"];
@zork explain["S008", fix, "Add the missing {&argument}.", "arity-missing"];

@zork explain["S009", why, "[The {what} ]{symbol} was {&declare:part} without mut, so it cannot {&change}."];
@zork explain["S009", why, "Only {&mutable} {&binding:pl} can {&change}."];
@zork explain["S009", fix, "{&declare} {symbol} with mut where it is {&declare:part}, if it needs to {&change}."];
@zork explain["S009", fix, "{&declare} it with mut if it needs to {&change}."];

// the plain "not declared mut" case, named so the report says which repair it
// needs: the same words the generic rows use, under the reason key
@zork explain["S009", why, "[The {what} ]{symbol} was {&declare:part} without mut, so it cannot {&change}.", "not-mut"];
@zork explain["S009", why, "Only {&mutable} {&binding:pl} can {&change}.", "not-mut"];
@zork explain["S009", fact, "{symbol} {&be@actual} {a actual:noun}", "not-mut"];
@zork explain["S009", fact, "{symbol} was {&declare:part} without mut[ at line {line}]", "not-mut"];
@zork explain["S009", fact, "{symbol} cannot {&change}", "not-mut"];
@zork explain[
    "S009",
    fix,
    "{&declare} {symbol} with mut where it is {&declare:part}, if it needs to {&change}.",
    "not-mut",
];
@zork explain["S009", fix, "{&declare} it with mut if it needs to {&change}.", "not-mut"];

// a value written through a view that is not mutable (book 2.2.4)
@zork explain[
    "S009",
    why,
    "A parameter that writes bytes needs mutable memory, and a str's bytes are read-only.",
    "str-as-mut-slice",
];
@zork explain["S009", fix, "Give it a byte buffer of its own: a mut array, sliced.", "str-as-mut-slice"];
@zork explain["S009", step, "{&make} a byte buffer of your own: a mut array", "str-as-mut-slice"];
@zork explain["S009", step, "{&pass} a slice of it to {callee}[ for {param}]", "str-as-mut-slice"];
@zork explain[
    "S009",
    why,
    "This parameter writes into the elements, but the slice it comes from is read-only.",
    "param-readonly-slice",
];
@zork explain["S009", fix, "Declare the parameter {symbol} as mut slice\\[...\\].", "param-readonly-slice"];
@zork explain["S009", fix, "Declare the parameter as a mut slice of a mut binding.", "param-readonly-slice"];
@zork explain["S009", step, "{&declare} the {&parameter} {symbol} as mut slice\\[...\\]", "param-readonly-slice"];
@zork explain[
    "S009",
    step,
    "{&pass} a slice of a mut binding wherever the {&function} is {&call:part}",
    "param-readonly-slice",
];
@zork explain["S009", step, "{callee} can {&write} into {symbol}", "param-readonly-slice"];
@zork explain[
    "S009",
    why,
    "This parameter writes into the elements, so the array they live in must be mutable.",
    "array-not-mut",
];
@zork explain["S009", fix, "Declare {symbol} with mut.", "array-not-mut"];
@zork explain["S009", fix, "Declare the binding with mut.", "array-not-mut"];
@zork explain["S009", step, "{&declare} {symbol} mut[ at line {line}]", "array-not-mut"];
@zork explain["S009", step, "{callee} can {&write} into {symbol}", "array-not-mut"];
@zork explain["S009", why, "This parameter writes into the elements, but this view is read-only.", "view-readonly"];
@zork explain["S009", fix, "-", "view-readonly"];
@zork explain[
    "S009",
    why,
    "Elements can be written only through a mut slice\\[T\\]; a plain slice\\[T\\] is read-only.",
    "write-through-view",
];
@zork explain[
    "S009",
    fix,
    "[Declare the parameter {symbol} as mut slice\\[...\\], and pass a slice of a mut binding.][Make the view a mut slice\\[...\\] of a mut binding, as in a\\[..\\].]",
    "write-through-view",
];
@zork explain["S009", step, "{&declare} the {&parameter} {symbol} as mut slice\\[...\\]", "write-through-view"];
@zork explain[
    "S009",
    step,
    "{&pass} a slice of a mut binding for {symbol} wherever the {&function} is {&call:part}",
    "write-through-view",
];

// ── across reports (`= see:` rows: what this report shares with an earlier one)

@zork explain["*", see, "The name {symbol} is also in the {earlier_code} error at line {earlier}."];

@zork explain["S010", why, "break and continue only {&work} inside a {&loop}."];
@zork explain["S010", fix, "{&move} it into a limit or over {&block}, or {&use} return."];

@zork explain["S011", why, "In {where}, the {&place} {&hold:3s} {expected} but the {&value} is {actual}."];
@zork explain["S011", why, "The {&place} {&hold:3s} {expected}, but the {&value} is {actual}."];
@zork explain["S011", why, "The {&value} does not {&fit} the {&type} of the {&place}."];
@zork explain["S011", fix, "{&convert} the {&value} with as."];

@zork explain["S012", why, "A scoped {&pointer} cannot {&leave} the {&function} whose memory it {&point:3s} into."];

@zork explain["S015", why, "A scoped {&pointer} can only {&be} {&pass:part} to a noescape or inout {&parameter}."];

@zork explain["S016", why, "This match has no {&arm:pl}, so it {&handle:3s} nothing."];
@zork explain["S016", fix, "{&add} at least one {&arm} or a default."];

@zork explain[
    "S017",
    why,
    "In {where}, {symbol} was {&move:part} or {&free:part} earlier, so it {&hold:3s} no {&value} now.",
];
@zork explain[
    "S017",
    why,
    "[{symbol}][This {&binding}] was {&move:part} or {&free:part} earlier, so it {&hold:3s} no {&value} now.",
];

@zork explain[
    "S018",
    why,
    "This {&pointer} {&point:3s} into memory that was {&move:part}, {&free:part} or lent to an inout {&parameter} since it was {&take:part}, so what it {&point:3s} at may {&be} gone.",
];
@zork explain["S018", fix, "{&take} it again after that, or {&copy} what it {&point:3s} at before."];

@zork explain["S019", why, "An inout {&argument} must {&be} the only way to {&reach} its memory during the {&call}."];
@zork explain[
    "S019",
    fix,
    "{&declare} a {&parameter} that is to {&be} lent on inout itself, or {&copy} the other {&argument} first.",
];

@zork explain["S020", why, "An owned {&value} has exactly one {&owner}, so it cannot {&be} {&copy:part}."];
@zork explain["S020", fix, "{&move} it with take or swap."];

@zork explain["S023", why, "In {where}, {symbol} might {&be} {&read:part} before it {&hold:3s} a {&value}."];
@zork explain["S023", why, "[{symbol}][This {&binding}] might {&be} {&read:part} before it {&hold:3s} a {&value}."];
@zork explain["S023", fix, "{&initialize} it on every path before this point."];

@zork explain["S041", why, "This match in {where} does not {&cover} every {&variant}."];
@zork explain["S041", why, "This match does not {&cover} every {&variant}."];
@zork explain["S041", fix, "{&add} the {&missing} {&arm:pl}, or a default."];

@zork explain["S042", why, "This {&variant} already has an {&arm} in this match."];

@zork explain["S046", why, "null on its own has no {&type}."];
@zork explain["S046", fix, "{&give} the {&binding} a {&type}, or {&write} null as T."];

@zork explain["S057", why, "Some path through {where} {&end:3s} without returning a {&value}."];
@zork explain["S057", why, "Some path through this {&function} {&end:3s} without returning a {&value}."];
@zork explain["S057", fix, "{&end} every path with return or halt."];

@zork explain["S086", why, "A meta-type {&name:3s} a family of {&type:pl}, not one {&type}."];
@zork explain["S086", fix, "{&use} a concrete {&type} from that family."];

@zork explain["S087", why, "The {&value} does not satisfy the refinement of its {&place}."];

@zork explain["C018", why, "In {where}, this io:: operation does not exist.", "unresolved-io"];
@zork explain["C018", why, "This io:: operation does not exist.", "unresolved-io"];
@zork explain["C018", fix, "Check the operation name, or import it from the io module.", "unresolved-io"];
@zork explain["C018", why, "In {where}, this store has no operation with this name.", "unresolved-op"];
@zork explain["C018", why, "This store has no operation with this name.", "unresolved-op"];
@zork explain["C018", fix, "Check the spelling, or add the operation to the store.", "unresolved-op"];
@zork explain["C018", why, "In {where}, a value of this type cannot be called or indexed.", "not-callable"];
@zork explain["C018", why, "A value of this type cannot be called or indexed.", "not-callable"];
@zork explain["C018", fix, "Call a function, or index an array, slice or pointer.", "not-callable"];
@zork explain["C018", why, "In {where}, a type is used where a value is expected.", "type-as-value"];
@zork explain["C018", why, "A type is used where a value is expected.", "type-as-value"];
@zork explain["C018", fix, "Use a value of that type, or declare a binding with ':' and the type.", "type-as-value"];

// ── codegen ────────────────────────────────────────────────────────────

@zork explain["C020", why, "Nothing {&name:part} {symbol} is {&declare:part} in {where} or {&import:part}."];
@zork explain["C020", why, "Nothing {&name:part} {symbol} is {&declare:part} or {&import:part} here."];
@zork explain["C020", why, "This {&name} is not {&declare:part} or {&import:part} here."];
@zork explain["C020", fix, "Check the spelling, or {&import} it with use."];

// a name that lives elsewhere (book 18.5): the why says which case it is; the
// reporter still builds the use[...] or qualified-name fix
@zork explain["C020", why, "This name is exported by a module that this file does not import.", "exported-unimported"];
@zork explain["C020", fix, "Add use\\[{suggestion} from {module}\\]; at the top of the file.", "exported-unimported"];
@zork explain["C020", fix, "Add a use line for that name's module at the top of the file.", "exported-unimported"];
@zork explain["C020", why, "This name is not declared here; an imported module exports it.", "imported-member"];
@zork explain[
    "C020",
    fix,
    "Write {module}::{suggestion}, or add use\\[{suggestion} from {module}\\]; at the top of the file.",
    "imported-member",
];
@zork explain[
    "C020",
    fix,
    "Write the module-qualified name, or add a use line at the top of the file.",
    "imported-member",
];
@zork explain[
    "C020",
    why,
    "{symbol} is not declared here; '{suggestion}' is, and it is {a actual:noun}, as needed.",
    "similar-name",
];
@zork explain["C020", why, "This name is not declared here, but a similar one is in scope.", "similar-name"];
@zork explain["C020", fix, "Replace {symbol} with '{suggestion}'.", "similar-name"];
@zork explain["C020", fix, "Replace it with the similar name that is in scope.", "similar-name"];
@zork explain["C029", why, "This module has no member with that name.", "no-member"];
@zork explain["C029", fix, "Replace {symbol} with '{suggestion}'.", "no-member"];
@zork explain["C029", fix, "Check the spelling: the module has no such member.", "no-member"];

@zork explain["C023", why, "Two {&function:pl} in this {&module} {&share} one {&name}."];

@zork explain["C040", why, "This {&member} is not {&public}, so it cannot {&be} {&use:part} outside its {&module}."];
@zork explain["C040", fix, "Mark it public, or export it."];

// ── driver ─────────────────────────────────────────────────────────────

@zork explain["D039", why, "No {&file} {&match:3s} this {&module} {&path} in the search {&path:pl}."];

@zork explain["D041", why, "The {&file} could not {&be} {&open:part}."];
@zork explain["D041", fix, "Check that the {&path} {&exist:3s} and is readable."];

@zork explain["D055", why, "sigc reads no setting named {symbol}, so this line changes nothing.", "toml-unknown"];
@zork explain[
    "D055",
    fix,
    "[Write {suggestion}][Remove it, or keep the project's own data in a table such as \\[project\\]].",
    "toml-unknown",
];

@zork explain[
    "D049",
    why,
    "These {&module:pl} {&import} each other in a {&cycle} and both run initializers: neither can go first.",
];
@zork explain[
    "D049",
    fix,
    "Give one constant initializers only, or {&move} what they {&share} into a {&module} both {&import}.",
];

// driver and build sites, by reason

@zork explain["D039", why, "--root names a directory with no SIGMA.toml in it.", "root-no-toml"];
@zork explain["D039", fix, "Point --root at the project directory, or create SIGMA.toml there.", "root-no-toml"];

@zork explain["D040", why, "The C that sigcc preprocessed for an internc block was not found.", "internc-missing"];
@zork explain[
    "D040",
    fix,
    "Build again; if it happens again, report it with the command that failed.",
    "internc-missing",
];

@zork explain[
    "D041",
    why,
    "[The cache file {what} could not be read][A module cache file could not be read].",
    "cache-read",
];
@zork explain["D041", fix, "Delete .sigma-cache and build again; if it happens again, report it.", "cache-read"];

@zork explain[
    "D041",
    why,
    "[The cache file {what} could not be written][A module cache file could not be written].",
    "cache-write",
];
@zork explain["D041", fix, "Check that the cache directory is writable and the disk is not full.", "cache-write"];

@zork explain[
    "D041",
    why,
    "[The library manifest {what} could not be read][A library manifest could not be read].",
    "lib-manifest",
];
@zork explain["D041", fix, "Build the library first, or fix the path that names it.", "lib-manifest"];

@zork explain[
    "D041",
    why,
    "[The library {what} was built for another target than {expected}][The library was built for another target].",
    "lib-target",
];
@zork explain[
    "D041",
    fix,
    "Rebuild the library for this target, or build the program for the library's target.",
    "lib-target",
];

@zork explain[
    "D041",
    why,
    "[The module interface {what} of a dependency library is missing][A dependency library's module interface is missing].",
    "lib-iface",
];
@zork explain["D041", fix, "Rebuild the library: its .sigi files are part of it.", "lib-iface"];

@zork explain[
    "D041",
    why,
    "[The golden output file {what} could not be read][A test's golden output file could not be read].",
    "golden-read",
];
@zork explain[
    "D041",
    fix,
    "Create it next to the test with the output the test expects, or fix the name the test gives it.",
    "golden-read",
];
@zork explain[
    "D041",
    why,
    "[The build file {what} does not exist][There is no build file here].",
    "build-file-missing",
];
@zork explain[
    "D041",
    fix,
    "Run sigc --build in the project directory, or name its build.sig or the directory that holds it.",
    "build-file-missing",
];
@zork explain["D041", why, "[The file {what} could not be read][A source file could not be read].", "source-read"];
@zork explain["D041", fix, "Check that the file exists and is readable.", "source-read"];

@zork explain[
    "D041",
    why,
    "[The file {what} could not be written][An output file could not be written].",
    "output-write",
];
@zork explain[
    "D041",
    fix,
    "Check that the output directory exists and is writable, and that the disk is not full.",
    "output-write",
];

@zork explain[
    "D041",
    why,
    "[The dependency file {what} could not be written][The dependency file could not be written].",
    "deps-write",
];
@zork explain[
    "D041",
    fix,
    "Check that the directory the dependency file goes in exists and is writable.",
    "deps-write",
];

@zork explain[
    "C041",
    why,
    "[The cache file {what} could not be written][A module cache file could not be written].",
    "cache-write",
];
@zork explain["C041", fix, "Check that the cache directory is writable and the disk is not full.", "cache-write"];

@zork explain[
    "C041",
    why,
    "[The file {what} could not be written][The output file could not be written].",
    "output-write",
];
@zork explain[
    "C041",
    fix,
    "Check that the output directory exists and is writable, and that the disk is not full.",
    "output-write",
];

@zork explain[
    "C041",
    why,
    "[The C of an internc block could not be written to {what}][The C of an internc block could not be written].",
    "internc-write",
];
@zork explain["C041", fix, "Check that the output directory exists and is writable.", "internc-write"];

@zork explain["D043", why, "A build file is compiled and run like a program, so it needs func main.", "no-main"];
@zork explain[
    "D043",
    fix,
    "Add func main that declares the targets with std::build::plan and calls plan::emit[].",
    "no-main",
];

@zork explain[
    "D046",
    why,
    "[The target {actual} is not one sigil can build for][sigil cannot build for this target].",
    "target",
];
@zork explain["D046", fix, "[Use one of {expected}][Use a Linux target for x86_64, aarch64 or riscv64].", "target"];

@zork explain["D047", why, "SIGMA.toml does not parse as TOML here.", "toml-syntax"];
@zork explain[
    "D047",
    fix,
    "Write key = value lines under [section] headers, with strings in double quotes.",
    "toml-syntax",
];

@zork explain["D047", why, "[{symbol} must be {expected}][This setting has the wrong kind of value].", "toml-kind"];
@zork explain[
    "D047",
    fix,
    "[Write the value of {symbol} as {expected}][Give the setting the kind of value the book lists].",
    "toml-kind",
];

@zork explain[
    "D047",
    why,
    "[{symbol} is {actual}, which is not one of {expected}][This setting has a value it does not accept].",
    "toml-value",
];
@zork explain["D047", fix, "[Use one of {expected}][Use a value the book lists].", "toml-value"];

@zork explain[
    "D049",
    why,
    "Every module left to build waits for another one, so no build order exists.",
    "order-stuck",
];
@zork explain[
    "D049",
    fix,
    "Find the modules that use each other and move what they share into a third.",
    "order-stuck",
];

@zork explain[
    "D052",
    why,
    "[{symbol} is not a per-file build setting std::build knows][This per-file build setting is not one std::build knows].",
    "unknown-setting",
];
@zork explain["D052", fix, "Use a key from std::build's per-file settings; the message lists them.", "unknown-setting"];

@zork explain[
    "D052",
    why,
    "[Two places set {symbol} for this file to different values][Two places set one per-file setting to different values].",
    "conflict",
];
@zork explain["D052", fix, "Keep one value: change or remove one of the two settings.", "conflict"];

@zork explain["D052", why, "@build[...] takes key = value pairs.", "malformed"];
@zork explain["D052", fix, "Write it as @build[key = value, ...].", "malformed"];

// ── warnings ───────────────────────────────────────────────────────────

@zork explain[
    "W023",
    why,
    "[{symbol}][This {&declaration}] {&hide:3s} {a &outer} {&declaration} with the same {&name}.",
];

@zork explain["W026", why, "This {&expression}'s {&value} is {&compute:part} and then {&throw:part} away."];

@zork explain["W027", why, "This {&code} can {&never} {&run}: the {&block} {&end:3s} before it."];

@zork explain[
    "W040",
    why,
    "[{what}][This control] in {where} reorders the text around it, so the {&code} can read differently.",
];
@zork explain[
    "W040",
    why,
    "[{what} reorders the text around it, so][This control reorders the text around it, so] the {&code} can read differently from what it is.",
];
@zork explain["W040", fix, "Replace {remove} with {insert}, so it is visible."];
@zork explain["W040", fix, "Delete {remove}: a comment does not need it."];
@zork explain["W040", fix, "If the {&string} needs it, write its bytes as \\xNN escapes so it is visible."];

@zork explain[
    "W038",
    why,
    "In {where}, the old {&value} of this owned {&place} may {&still} {&hold} memory, which {&leak:3s}.",
];
@zork explain[
    "W038",
    why,
    "The old {&value} of this owned {&place} may {&still} {&hold} memory, which {&leak:3s} here.",
];

@zork explain[
    "W015",
    why,
    "In {where}, deref with a {&type} reads the memory as that {&type}, whatever p {&point:3s} to.",
];
@zork explain["W015", why, "deref with a {&type} reads the memory as that {&type}, whatever p {&point:3s} to."];
@zork explain["W015", fix, "Leave out the T when the {&pointer} already has the right {&type}."];

@zork explain["W019", why, "In {where}, only the real part of the complex {&value} is kept."];
@zork explain["W019", why, "Only the real part of the complex {&value} is kept."];
@zork explain["W019", fix, "Take the real or imaginary part explicitly to say which one you mean."];

@zork explain["W028", why, "In {where}, a foreign {&function} is {&call:part} without #[unsafe_ffi]."];
@zork explain["W028", why, "A foreign {&function} is {&call:part} without #[unsafe_ffi]."];
@zork explain["W028", fix, "Mark the foreign declaration #[unsafe_ffi], or wrap the {&call} in a safe {&function}."];

@zork explain["W031", why, "In {where}, a contract could not be proven, so it is checked at run time."];
@zork explain["W031", why, "A contract could not be proven, so it is checked at run time."];

@zork explain["W032", why, "In {where}, unsafe contract_off turns this contract off."];
@zork explain["W032", why, "unsafe contract_off turns this contract off."];

@zork explain["W036", why, "{where} is public, but its error set is inferred, so it can change without notice."];
@zork explain["W036", why, "A public {&function} infers its error set, so it can change without notice."];
@zork explain["W036", fix, "Name the error set with an errset in the return type."];

@zork explain["W037", why, "{where} is #[unchecked], so its unproven bounds checks are removed."];
@zork explain["W037", why, "This {&function} is #[unchecked], so its unproven bounds checks are removed."];

@zork explain["W039", why, "In {where}, {actual} already matches every value, so this arm can {&never} {&run}."];
@zork explain["W039", why, "{actual} already matches every value, so this arm can {&never} {&run}."];
@zork explain["W039", why, "In {where}, {symbol} binds a new name: no constant of that name is in scope."];
@zork explain["W039", why, "This arm can {&never} {&run}, or it binds a name that looks like a constant."];
@zork explain["W039", fix, "Move this arm before {actual}, or delete it."];
@zork explain["W039", fix, "Check the spelling of {symbol}, or write it in lower case if it is meant as a binding."];
@zork explain["W039", fix, "Move the arm before the catch-all, or check the constant's spelling."];

// Zork as a language feature (book 23.21) and the backend tools (Z10)
@zork explain["S103", why, "A @zork declaration or raise does not have the form the book gives it."];
@zork explain["S103", fix, "Use a known form (domain, code, explain, idiom, noun, frame, schema, deprecated, misuse)."];
@zork explain["S104", why, "The raise names a code that no @zork code[...] declares, or one code has two titles."];
@zork explain["S104", fix, "Declare the code once with @zork code[...] in the library that raises it."];
@zork explain["W042", why, "The function is marked @zork deprecated, so its library wants it replaced."];
@zork explain["W042", fix, "Call what the deprecation names instead."];
@zork explain["N001", why, "Both operands are the same expression, so the result never changes."];
@zork explain["N001", fix, "Compare or combine the two values that were meant."];
@zork explain["N002", why, "Assigning a place its own value does nothing; another value was meant."];
@zork explain["N002", fix, "Assign the value that was meant, or drop the statement."];
@zork explain["N003", why, "An unsigned value is never below zero, so the comparison has one answer."];
@zork explain["N003", fix, "Compare with == 0 or != 0, or use a signed type if negatives can occur."];
@zork explain["N004", why, "The condition is evaluated and nothing happens either way."];
@zork explain["N004", fix, "Fill in the body, or drop the if."];
@zork explain["N005", why, "A constant condition decides the branch before the program runs."];
@zork explain["N005", fix, "Write the real condition; limit \\{ \\} is the loop that runs until it breaks."];
@zork explain["N006", why, "io::print takes any number of values, so two print statements do the work of one."];
@zork explain["N006", fix, "Write one io::print with the values of both, in order."];
@zork explain["N007", why, "Comparing a bool with a bool literal only restates the bool."];
@zork explain["N007", fix, "Write the condition itself, or !condition for == false."];
@zork explain["N008", why, "The branches return the condition's own value."];
@zork explain["N008", fix, "Return the condition, or its negation."];
@zork explain["N009", why, "Two nested ifs with no else run their body when both conditions hold."];
@zork explain["N009", fix, "Join the conditions with && in one if."];
@zork explain["N010", why, "The function returns there anyway."];
@zork explain["N010", fix, "Drop the return."];
@zork explain["N011", why, "A long parameter list is hard to call correctly; its values usually belong together."];
@zork explain["N011", fix, "Group related parameters in a store, or split the function."];
@zork explain["N012", why, "Nothing in the loop leaves it, so it runs until the program is stopped."];
@zork explain["N012", fix, "Add the exit, or @nit allow it where the loop runs forever on purpose."];
@zork explain["N013", why, "Readers of a public function need to know what it does without reading its body."];
@zork explain["N013", fix, "Write a // comment above it saying what it does."];
@zork explain["N014", why, "The if's body never falls through, so the else only adds nesting."];
@zork explain["N014", fix, "Drop the else and unindent its body after the if."];
@zork explain["N015", why, "A public unsafe function puts its rules on every caller, so it says why it is unsafe."];
@zork explain["N015", fix, "Write // unsafe: <reason> on the line directly above it."];
@zork explain["N016", why, "The project keeps its public unsafe surface to a reviewed list."];
@zork explain["N016", fix, "Make it private, internal or safe, or add \"path name\" to the list after review."];
@zork explain[
    "N017",
    why,
    "Shifts and bitwise operators bind differently from arithmetic, so the grouping is easy to misread.",
];
@zork explain["N017", fix, "Add the parentheses that say which grouping is meant."];
@zork explain["N018", why, "Every bit is shifted out, so the result is 0 (or the sign) whatever the value."];
@zork explain["N018", fix, "Shift a wider type, or by less than its width."];
@zork explain["N019", why, "The C side will read or write past the end of the Sigma buffer."];
@zork explain["N019", fix, "Pass the buffer's real size (sizeof the buffer), or a larger buffer."];
@zork explain["N020", why, "Control never reaches the statement, so it never runs."];
@zork explain["N020", fix, "Delete it, or move it before the statement that leaves."];
@zork explain[
    "N021",
    why,
    "Below the inner binding the outer pointer is out of reach, though reads look like they use it.",
];
@zork explain["N021", fix, "Give the inner binding its own name."];
@zork explain["N022", why, "C functions report failure through their result; dropping it hides the failure."];
@zork explain["N022", fix, "Test the result (if[r < 0]), or bind it and say why it can be ignored."];
@zork explain["N023", why, "Nothing ever gives the memory back, so every call leaks it."];
@zork explain["N023", fix, "Free it before the function ends (defer free[...]), or return or store it."];
@zork explain["N024", why, "An allocation fails with 0; arithmetic or deref on it then touches address 0."];
@zork explain["N024", fix, "Test it first: if[p == 0], return or fail before using it."];
@zork explain[
    "N025",
    why,
    "The caller expects callee-saved registers unchanged across the call; the body clobbers one.",
];
@zork explain["N025", fix, "Save the register first and restore it before returning (push/pop, stp/ldp, sd/ld)."];
@zork explain[
    "N026",
    why,
    "Each iteration copies every byte of the value; calls pass stores by reference, but a binding copies.",
];
@zork explain["N026", fix, "Read the fields you need, or keep one copy outside the loop."];
@zork explain["N027", why, "Each iteration allocates again; one allocation outside the loop, reused, is cheaper."];
@zork explain["N027", fix, "Allocate once before the loop and reuse the memory."];
@zork explain["N028", why, "The conversion copies the value into the same type and does nothing else."];
@zork explain["N028", fix, "Drop the as."];
@zork explain["N029", why, "The C function takes raw pointers and NUL-terminated text; the Sigma one is checked."];
@zork explain["N029", fix, "Use the std function the message names."];
@zork explain[
    "N030",
    why,
    "The value is computed and dropped; a name nothing reads usually means a bug or leftover code.",
];
@zork explain[
    "N030",
    fix,
    "Drop the binding, or call it as a statement to keep it for its effect; prefix _ to keep it.",
];
@zork explain["N031", why, "An unused import adds a dependency and misleads readers about what the module uses."];
@zork explain["N031", fix, "Remove the name from the use."];
@zork explain["N032", why, "A bare number says nothing about what it means, and changing it means finding every copy."];
@zork explain["N032", fix, "Name it: const MAX_RETRIES: i64 = 5;."];
@zork explain["N033", why, "Every branch is a path to test and read; past a point the function is hard to follow."];
@zork explain["N033", fix, "Split the function into smaller ones with names."];
@zork explain[
    "N034",
    why,
    "The exiting branch is a guard: keeping it in an else adds a level of nesting to the normal path.",
];
@zork explain[
    "N034",
    fix,
    "Invert the condition and handle the exiting branch first; let the normal path continue after the if.",
];
@zork explain[
    "N035",
    why,
    "The block grants a capability nothing uses: it adds nesting and hides where raw memory really is.",
];
@zork explain[
    "N035",
    fix,
    "Drop the @unsafe \\{ \\} and keep its statements, or narrow it to the operation that needs it.",
];
@zork explain[
    "N036",
    why,
    "A record read by byte offset says nothing of what the field is and breaks when the layout changes.",
];
@zork explain["N036", fix, "Declare the record as a store and read the field by name through a typed pointer."];
@zork explain["N037", why, "Each level is one more condition to hold in mind; deep code hides its normal path."];
@zork explain[
    "N037",
    fix,
    "Return early from the exceptional cases, or move the inner part into a function with a name.",
];
@zork explain[
    "N001",
    fix,
    "Compare or combine the two values that were meant; if the constant result is wanted, write it.",
];
@zork explain[
    "N003",
    why,
    "An unsigned value is never below zero, so this comparison has one answer whatever the value.",
];
@zork explain[
    "N006",
    why,
    "io::print takes any number of values, so two print statements in a row do the work of one.",
];
@zork explain[
    "N011",
    why,
    "A long parameter list is hard to call correctly and usually holds values that belong together.",
];
@zork explain[
    "N015",
    why,
    "A public unsafe function puts its safety rules on every caller, so it states why it is unsafe.",
];
@zork explain[
    "N016",
    fix,
    "Make the function private, internal or safe, or add \"path name\" to [nit.config] public_unsafe after review.",
];
@zork explain["D053", why, "A backend tool could not start its work: an option, a file or a program it runs."];
@zork explain["D053", fix, "Check the option or path the message names, and that the assembler is installed."];
@zork explain["D046", why, "--linker=sigld was asked for, but sigld cannot link this program.", "linker"];
@zork explain["D046", fix, "Build sigld and give it the C library, or link with the target gcc.", "linker"];
@zork explain["E035", why, "A check inside sigil failed: this is a bug in sigil, not in the program."];
@zork explain["E035", fix, "Report it with the kept input and the command the report gives."];
@zork explain[
    "S105",
    why,
    "onerror sees the error a function returns, so the function must return T!E.",
    "onerror-result",
];
@zork explain["S105", fix, "Return T!E from the function, or use defer for cleanup.", "onerror-result"];
@zork explain["S105", why, "The error is already leaving; onerror only adds context to it.", "onerror-leaves"];
@zork explain["S105", fix, "To recover from the error, use catch where the call is made.", "onerror-leaves"];

// ── effects, handlers and import grants (book 17.9.4, 17.9.5, 18.5.8) ──
@zork explain[
    "S125",
    why,
    "A declared effect set is a limit on everything the function calls, not only on its own body.",
];
@zork explain["S125", fix, "Add the effect to effect[...], or drop the call that brings it in."];
@zork explain[
    "S126",
    why,
    "An operation has no code of its own: it runs an arm of the handler that its callers pass down.",
];
@zork explain[
    "S127",
    why,
    "The arms are the operations' code while the handler is in force, so they must fit them exactly.",
];
@zork explain["S128", why, "resume gives an operation its result, and only the arm running that operation can do so."];
@zork explain[
    "S129",
    why,
    "An abort ends every function up to the handler, and each must show that in its signature.",
];
@zork explain[
    "C066",
    why,
    "An import that says `with` limits what the module may do here, through any depth of calls.",
];
@zork explain["C066", fix, "Add the effect to the import's `with`, or use something that does not need it."];
@zork explain["C067", why, "In a module with defaults[capabilities], every import of a module states what it may do."];

/*
 * ── frame defaults: any code ────────────────────────────────────────────
 * No prose of its own? The grammar engine falls back to these when a report
 * filled the frame (grammar: zork_explain). Each needs the field it names, so
 * the sentence says only what the report knows; a frame that knows nothing
 * stays silent rather than guess.
 */
@zork explain["*", why, "In {where}, expected {expected}, but found {actual}."];
@zork explain["*", why, "Expected {expected}, but found {actual}."];
@zork explain["*", why, "In {where}, expected {expected}."];
@zork explain["*", why, "Expected {expected} here."];
@zork explain["*", why, "In {where}, something is missing: {insert}."];
@zork explain["*", why, "Something is missing here: {insert}."];
@zork explain["*", why, "In {where}, {remove} does not belong here."];
@zork explain["*", why, "{remove} does not belong here."];
@zork explain["*", fix, "Add {insert}."];
@zork explain["*", fix, "Remove {remove}."];
// no default fix from {expected}: writing a type name is not a repair
