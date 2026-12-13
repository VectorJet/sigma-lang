// std/zork/catalog — every diagnostic code. GENERATED, DO NOT EDIT.
//
// Regenerate with: sigc run tools/zork/gencatalog.sigs
// Source: docs/book/parts/33-appa.md (codes, descriptions) and the chapters
// that name each code (book sections). To change a row, change the book.
//
// One code per line: @zork code[CODE, SEVERITY, TITLE, SECTIONS];
//
//   SEVERITY  error, warning, fatal (internal) or retired
//   SECTIONS  book sections, comma-separated (a capital letter is an appendix), or ""
//
// The compiler embeds this file (sigma/zork/registry.sig, book 23.21); a
// library declares its own codes the same way.

mode[functional];

// ── L (lexer) ──
@zork code["L001", error, "Lexer buffer overflow; source file too large", ""];
@zork code["L002", error, "Unterminated string literal", "28.2.2,28.7,28.12"];
@zork code["L003", error, "Unterminated block comment", "28.7"];
@zork code["L004", error, "Invalid character in source", "28.7"];
@zork code["L005", error, "Unknown escape sequence", "28.7"];
@zork code["L006", error, "Malformed '\\xNN' hex escape", "28.7,28.12"];
@zork code["L007", error, "Malformed number: letters run into its digits ('2name', '12abc'); identifiers cannot start with a digit and literal suffixes are reserved", "28.7"];
@zork code["L008", error, "Malformed float literal: a second decimal point ('1.2.3')", "28.7"];
@zork code["L009", error, "Radix prefix with no digits ('0x', '0b', '0o', '0x_')", "28.7"];
@zork code["L010", error, "Digit the literal's radix does not have ('0b102', '0o89', '0x1g')", "28.7"];
@zork code["L011", error, "Misplaced digit separator: '_' goes between two digits or right after a radix prefix ('42_', '4__2', '1._5', '1.5_e2', '1e_2')", "28.7"];
@zork code["L012", error, "Exponent with no digits ('1e', '1e+', '1.5e-')", "28.7"];
@zork code["L013", error, "Character literal that is not one character ('''', ''ab''), or byte literal that is not one byte ('b''', 'b'ab'', 'b'Ā'')", "28.7"];
@zork code["L014", error, "Invalid UTF-8 in source (stray continuation byte, truncated or overlong sequence, surrogate, beyond U+10FFFF)", "28.7"];
@zork code["L015", error, "Incomplete escape: a backslash at the end of a line (Sigma has no line continuation) or of the file", "28.7"];
@zork code["L016", error, "Character that cannot be part of an identifier (not XID_Start / XID_Continue, Unicode UAX #31)", "28.7"];
@zork code["L017", error, "Invisible or space-like character (zero-width space, no-break space, byte order mark past the start), bidirectional control outside comments and strings, or a bare carriage return line ending", "28.2.2,28.7"];
@zork code["L018", error, "Malformed interpolated string: a '{' with no '}', a single '}', an empty '{}', or a format spec, not yet supported (Section 4.6.1)", "4.6.1"];

// ── P (parser) ──
@zork code["P001", error, "Syntax error (general parse failure)", "13.8,24.3,27.11.1"];
@zork code["P002", error, "Unexpected end of file", ""];
@zork code["P003", error, "Unclosed delimiter (missing bracket/brace/paren)", ""];
@zork code["P031", error, "Compile-time evaluation failure in a constant expression: undefined name, division by zero, overflow, or a dimension that is not a compile-time constant", "2.2.5.4,2.6,6.3"];
@zork code["P036", error, "Reserved keyword used as an identifier", "28.12"];
@zork code["P037", error, "A syntax extension's form does not match its pattern (a literal token is missing, or a procedural form's parse function does not find a token or leaves tokens unread), or its word is already a keyword (Section 22.17)", "22.14,22.17,22.17.1"];
@zork code["P038", error, "The compile-time keyword written without its '@': 'comptime func', 'comptime { }' or 'comptime on[...]' instead of '@comptime ...' (Section 22.1)", "22.1,22.14"];
@zork code["P039", error, "A '@decl' sentence that sigdecl's grammar cannot read: not a declaration, definition or condition, or a word outside its word list (Section 23.22)", "23.22.3,23.22.4"];
@zork code["P040", error, "The unsafe keyword written without its '@': 'unsafe { }', 'unsafe func' or 'unsafe op' instead of '@unsafe ...' (Section 5.15)", "5.15,28.2.3"];

// ── S (semantic) ──
@zork code["S004", error, "Binary/bitwise expression type mismatch (operands not assignable)", "2.2.1,3.6,6.3"];
@zork code["S005", error, "Binding initializer not assignable to the declared type (including a literal out of the type's range)", "3.6,4.4.1,16.1.2"];
@zork code["S006", error, "Type mismatch in a constrained context: return type, deref of 'void', ambiguous 'null' assignment, 'void' as a union variant, or an implicit conversion that requires 'as'", "2.2.1,3.3.5,3.6"];
@zork code["S007", error, "Call argument type mismatch", "2.2.3,3.3.5,3.6"];
@zork code["S008", error, "Call argument count mismatch", "11.7,11.10,11.13"];
@zork code["S009", error, "Cannot mutate an immutable binding", "8.6,8.9,8.11"];
@zork code["S010", error, "'break' or 'continue' used outside a loop", "10.5,10.6,10.18"];
@zork code["S011", error, "Assignment type mismatch: the value is not assignable to the target place (variables, store fields, field initializers, store op bodies)", "3.6,8.11,9.10"];
@zork code["S012", error, "Scoped pointer escape: return (outside the single-source rule or the 'from' clause, Section 5.9.1), or a 'from' clause naming no such parameter", "5.9,5.9.1,5.15"];
@zork code["S013", error, "Scoped pointer escape: store into a global", "5.9,5.9.2,28.10.6"];
@zork code["S014", error, "Scoped pointer escape: store through a deref (outside a same-root region store)", "5.9,5.12,28.10.6"];
@zork code["S015", error, "Scoped pointer escape: argument to a parameter that is neither 'noescape' nor 'inout'", "5.9,5.9.1,8.11"];
@zork code["S016", error, "Empty match statement (no cases, no default)", "10.9.3"];
@zork code["S017", error, "Use of a binding after its owned value was moved or freed", "5.10,5.13,5.15"];
@zork code["S018", error, "Use of a pointer after its root was invalidated (moved, freed, 'take'/'swap' through it, or lent 'inout')", "5.11,5.15,10.8.1"];
@zork code["S019", error, "Exclusivity violation: an 'inout' argument shares its root with another argument, is rooted at a 'noescape' parameter, or 'take'/'swap'/free goes through a 'noescape' parameter", "5.9.1,5.11,9.10"];
@zork code["S020", error, "Illegal duplication or move of an owned value: copying an 'own', moving out of memory without 'take'/'swap', borrowing through an 'own' in static storage, an 'own closure' from a closure that has other holders, or 'drop' of a closure that is not owned", "5.10,13.16.2,16.2.3"];
@zork code["S021", error, "Thread entry is not 'isolated', or captures a non-sendable value", "5.13,13.16.4,25.5.8"];
@zork code["S022", error, "A 'store[region]' op releases memory through a 'self' that is neither 'inout' nor 'own'", "5.12"];
@zork code["S023", error, "Read of a binding or field that is neither definitely initialized nor zero-valid", "5.14,5.15,9.10"];
@zork code["S037", error, "Typed 'expr' bind type mismatch (e.g. 'func' signature)", "3.6,13.5,13.8"];
@zork code["S038", error, "Cannot call a non-function field (e.g. 'p.x[args]' where 'x' is not a func)", "11.13,13.8,13.15"];
@zork code["S039", error, "Integer width exceeds available compiler resources (the compiler stops cleanly; widths are never rounded down)", "1.4,2.2.5.2"];
@zork code["S040", retired, "(retired: accessing a union payload without 'match' or 'as' is S004, and a mismatched 'as' is S044)", "12.12"];
@zork code["S041", error, "Non-exhaustive 'match' (missing variants)", "10.10,10.9.1,10.9.3"];
@zork code["S042", error, "Duplicate variant arm in 'match'", "12.7,12.12"];
@zork code["S043", error, "Integer nullable offset overflow", "12.3,12.12"];
@zork code["S044", error, "'as' cast on a union where the target variant is not in the union", "12.12,13.15,25.5.13"];
@zork code["S045", error, "Impure expression in a place index (side effects in a subscript)", "9.2,9.10"];
@zork code["S046", error, "Ambiguous 'null' literal (no context, no explicit type)", "16.1.2,16.4"];
@zork code["S047", error, "Ambiguous function return type (multiple returns or missing return)", "1.2,16.1.3,16.4"];
@zork code["S048", error, "Recursive generic instantiation (infinite expansion)", "16.2.3,16.4"];
@zork code["S049", error, "Generic function used as a value without instantiation", "16.2.6,16.3,16.4"];
@zork code["S050", error, "Type parameter bound violation (e.g. calling '+' on 'T: word')", "16.2.2,16.4,17.13"];
@zork code["S051", error, "'main' defined in a functional module", "18.2.2,18.4,18.13"];
@zork code["S052", error, "Non-constant value in a CTE context (e.g. a 'const' init depends on a runtime variable)", "21.2,21.11,21.12"];
@zork code["S053", error, "CTE recursion or operation limit exceeded", "21.3,21.11"];
@zork code["S054", error, "Impure function called in a CTE context", "17.9,17.9.1,21.6"];
@zork code["S055", retired, "(retired: an out-of-range 'as' during folding is P031)", ""];
@zork code["S056", error, "Self-reference in a field initializer", "14.3.1,14.13,28.12"];
@zork code["S057", error, "Missing 'return' / 'halt' in a non-void function", "10.4,10.14,10.16"];
@zork code["S058", error, "'match' discriminant is 'any' or 'sym' (must be concrete)", "10.9.3,10.24"];
@zork code["S059", error, "Mismatched C ABI signature in a foreign declaration", "26.4,26.10"];
@zork code["S060", error, "'@comptime' function depends on a runtime value", "22.2,22.14,22.15.2"];
@zork code["S061", error, "Infinite recursion in '@comptime' evaluation", "22.14"];
@zork code["S062", error, "'@ast' block is malformed, or a generator returns something that is not code", "22.10,22.14,22.15.3"];
@zork code["S063", error, "Implicit capture without explicit capture list", "13.15,13.16.3,19.3.1"];
@zork code["S064", error, "Illegal borrow escape (borrow-capturing closure escapes defining scope)", "13.15,13.16.4,28.10.7"];
@zork code["S065", error, "Capture of invalid binding (name not in enclosing lexical scope)", "13.15"];
@zork code["S066", error, "Forbidden func/closure conversion (non-zero-capture closure to func)", "13.15,28.10.7"];
@zork code["S067", error, "Closure used in FFI context without explicit adapter", "13.15,13.16.4,28.10.7"];
@zork code["S068", error, "Non-ABI-compatible width in a 'foreign' function (non-standard integer width)", ""];
@zork code["S069", error, "Zero-width integer type (width must be positive)", ""];
@zork code["S070", error, "sigIL dominance violation (use before def)", "29.7,29.13,29.14"];
@zork code["S071", error, "sigIL type mismatch", "29.13"];
@zork code["S072", error, "sigIL block missing terminator", "29.13"];
@zork code["S073", error, "sigIL phi node incomplete (missing predecessor)", "29.13"];
@zork code["S074", error, "sigIL load/store type mismatch", "29.13,29.15.5"];
@zork code["S075", error, "sigIL 'chk' on a non-pointer", "29.13"];
@zork code["S076", error, "sigIL temporary used but never defined", "29.13"];
@zork code["S077", error, "sigIL block label defined twice in one function", "29.13"];
@zork code["S078", error, "sigIL 'ret' does not match the function's declared return type", "29.13"];
@zork code["S079", error, "sigIL top-level name (function, data, type, const) defined twice", "29.7,29.13"];
@zork code["S080", error, "Contract condition is not a pure expression (it may call only functions annotated 'pure')", "17.9,17.14"];
@zork code["S081", error, "Provable contract violation at call site or in comptime evaluation", "17.12,17.14,23.10"];
@zork code["S082", error, "'old[]' used outside a postcondition", "17.14"];
@zork code["S083", error, "Invariant violated by construction (provable)", "17.14"];
@zork code["S084", error, "Unverifiable invariant without runtime check under '-Z deny-unchecked'", "17.13,17.14,27.6"];
@zork code["S085", error, "Loop invariant fails on entry (comptime-executed loop)", "17.14"];
@zork code["S086", error, "A meta-type used where a concrete type is required (it cannot be instantiated, Section 1.2)", "1.2,3.3.3"];
@zork code["S087", error, "A value provably violates the refinement of the slot it is bound to (Section 2.3.3)", "2.3.3"];
@zork code["S088", error, "'guard' failure block does not terminate on every path", "10.6.1"];
@zork code["S090", error, "Invalid '?' propagation (function does not return a compatible Result/Option error type)", "23.5,23.6.3,23.20"];
@zork code["S091", error, "'option::unwrap' on a possibly-null Option without proof or an inserted runtime check", "25.5.12"];
@zork code["S092", error, "Unhandled 'Err' produced during comptime evaluation", "23.10"];
@zork code["S096", error, "'catch' applied to a non-'Result'/non-'Option' type", "23.6.3,23.20"];
@zork code["S097", error, "Uncaught error variant in selective 'catch' cannot propagate into the enclosing function's return type", "23.6.3,23.20"];
@zork code["S099", error, "Inferred error set is empty (the function has no error paths; use 'return[T]' instead of 'return[T!_]')", "23.4.3,23.20"];
@zork code["S100", error, "Inferred error set is not assignable to the explicitly declared error type in 'T!E'", "23.4.3,23.20"];
@zork code["S093", error, "Invalid slice range provable at compile time: end below start − 1 ('a..a-1' is the empty slice), or a constant range outside a fixed-size array", "6.10,6.15"];
@zork code["S094", error, "Recursive store without indirection (a size cannot be computed)", "14.10,14.13"];
@zork code["S101", error, "Type alias refers to itself, directly or through other aliases (a recursive type must be a store)", "16.2.6"];
@zork code["S102", error, "Constant depends on its own value, directly or through other constants", "21.1"];
@zork code["S095", error, "'as[truncate]' applied to a conversion that is not a truncation (float-to-integer, integer-to-float, complex conversion)", "7.3.1,7.11,7.12"];
@zork code["S103", error, "Malformed '@zork' declaration or raise: an unknown form, a missing argument, a code that is not capital letters then digits, or a severity its '@zork code[...]' does not declare (Section 23.21)", "23.21.1,23.21.2"];
@zork code["S104", error, "'@zork[...]' raises a code no '@zork code[...]' declares, or a code is declared twice with different titles (Section 23.21)", "23.21.1,23.21.2"];
@zork code["S105", error, "'onerror' in a function that does not return 'T!E', or an 'onerror' body that would leave the scope itself ('return', '?', or 'break'/'continue' out of the body) (Section 23.7.3)", "23.7.3"];
@zork code["S106", error, "A '@placeholder' function that no 'on[checked]' or 'on[done]' listener defined (Section 22.16)", "22.14,22.16"];
@zork code["S109", error, "A generator's code is the wrong category for where it is spliced: an expression where declarations go, or declarations where an expression goes (Section 22.15)", "22.14,22.15.3,22.15.4"];
@zork code["S110", error, "'@comptime on[...]' names an event that is not 'store', 'func', 'done' or 'checked' (Section 22.16)", "22.14,22.16"];
@zork code["S111", error, "'make_store' / 'make_enum' written without their '@' (Section 22.5.1)", "22.14"];
@zork code["S112", error, "A '@decl' spec and the declaration it describes disagree (Section 23.22)", "23.22"];
@zork code["S113", error, "A '@decl' block describes a function the module never defines (Section 23.22)", "23.22"];
@zork code["S114", error, "A SigScript ('.sigs') file has top-level statements and also declares 'func main': its statements are the entry point (docs/internals/sigscript-syntax.md §2.2)", ""];
@zork code["S115", error, "A SigScript module imports, directly or through a user module, a std module whose capability the script's 'caps[...]' does not grant (docs/internals/sigscript-syntax.md §2.5)", ""];
@zork code["S116", error, "'@unsafe', 'foreign', '@asm' or '@sigil' in a SigScript file without the 'unsafe' / 'ffi' capability (§2.5)", ""];
@zork code["S117", error, "'caps[...]' names a capability that does not exist (§2.5)", ""];
@zork code["S124", error, "'return' used outside a function: module-level code (an initializer's block or 'match' arm) has nothing to return from (Section 10.4)", "10.4,10.24"];
@zork code["S118", error, "'@profile[...]' names something that is not a profile, 'public[...]' names no parameter of the function or appears in a named profile, or a named profile includes itself (Section 17.9.3)", "17.14"];
@zork code["S119", error, "A profiled function calls a function that does not promise its profile, or calls through a function value (Section 17.9.3)", "17.14"];
@zork code["S120", error, "A 'no_alloc' function makes a closure whose environment goes on the heap (Section 17.9.3)", "17.14"];
@zork code["S121", error, "A 'no_panic' function holds a trap path: 'panic', a runtime-checked contract, checked arithmetic, a possibly-zero divisor, an unproven index, a slice, or 'as' on a union (Section 17.9.3)", "17.14"];
@zork code["S122", error, "A 'no_recursion' or 'bounded_stack' function calls itself or closes a call cycle (Section 17.9.3)", "17.9.3,17.14"];
@zork code["S123", error, "A 'constant_time' function branches, loops, matches, indexes, divides or does checked arithmetic on a secret (Section 17.9.3)", "17.9.3,17.14"];

// ── C (codegen) ──
@zork code["C016", error, "Internal: null statement in a function body", ""];
@zork code["C017", error, "Undeclared namespace", "13.15,15.10"];
@zork code["C018", error, "Unresolved operation", "13.15,15.10,17.13"];
@zork code["C020", error, "Undefined variable / unsupported built-in constant", "2.2.1,2.2.4,6.8.2"];
@zork code["C021", retired, "(retired: a program without 'main' is a valid no-op)", ""];
@zork code["C022", retired, "(retired: a module without functions is valid)", ""];
@zork code["C023", error, "Duplicate function / duplicate 'main'", "18.4,18.6.1,18.13"];
@zork code["C024", retired, "(retired: duplicate names are D024)", ""];
@zork code["C025", error, "Member access: bad base", ""];
@zork code["C026", error, "Member access: too many arguments", ""];
@zork code["C027", error, "Member access: array indexing error", ""];
@zork code["C028", error, "Member access: variable is not a store", "9.7,14.13,19.5"];
@zork code["C029", error, "Member access: unknown field name", "19.5,19.11,20.8"];
@zork code["C031", retired, "(retired: compile-time division by zero is P031)", ""];
@zork code["C032", retired, "(retired: diagnostics of the seed compiler's built-in variadic 'io' forms; 'io' is ordinary library code, Section 15.7)", "15.7"];
@zork code["C033", retired, "(retired: diagnostics of the seed compiler's built-in variadic 'io' forms; 'io' is ordinary library code, Section 15.7)", "15.7"];
@zork code["C034", retired, "(retired: diagnostics of the seed compiler's built-in variadic 'io' forms; 'io' is ordinary library code, Section 15.7)", "15.7"];
@zork code["C035", retired, "(retired: diagnostics of the seed compiler's built-in variadic 'io' forms; 'io' is ordinary library code, Section 15.7)", "15.7"];
@zork code["C036", error, "Store field / store global var is not public", "14.11,14.13,20.4"];
@zork code["C040", error, "Module member is not public", "11.3,11.10,11.13"];
@zork code["C041", error, "Failed to open the output file for writing", ""];
@zork code["C042", error, "Import not allowed between these module modes", "18.2.3,18.13"];
@zork code["C043", error, "Cycle in the execution graph (contradictory ordering)", "18.3,18.13"];
@zork code["C044", error, "Execution hook restates an edge already in the timeline", "18.3,18.13"];
@zork code["C045", error, "'functional' root module without exactly one 'timeline'", "18.2.3,18.13"];
@zork code["C046", retired, "(retired: an initialization cycle between modules is D049)", ""];
@zork code["C047", error, "Top-level executable statement in a 'classic' or 'functional' module", "18.2.2,18.13"];
@zork code["C048", error, "More than one 'timeline' in a program", "18.3,18.13"];
@zork code["C051", error, "Unknown type (type lookup failed)", "6.10,19.4,19.11"];
@zork code["C060", error, "Undefined foreign symbol (link-time error)", "26.10"];
@zork code["C061", error, "Attempting to re-export a private symbol", "20.5,20.11"];
@zork code["C062", error, "Duplicate export name (two re-exports, or a re-export and a declaration, with the same name)", "20.5,20.11"];
@zork code["C063", error, "Module member accessed with '.'; write 'module::member' (fix-it)", "18.5.1,18.13,19.5"];
@zork code["C064", error, "'::' after something that is not a module; use '.' (fix-it)", "18.5.1,18.13,19.5"];
@zork code["C065", error, "A glob use whose source is a module, not an enum or error set", "18.5.7"];
@zork code["C080", error, "Unsupported sigIL op for the target architecture", "30.15"];
@zork code["C081", error, "Register allocation failed (too many live temporaries)", "30.15"];
@zork code["C082", error, "Frame size exceeds the architecture limit", "30.15"];
@zork code["C083", error, "Unaligned load/store (on strict-alignment targets)", "30.15"];
@zork code["C084", error, "Dynamic 'alloca' not supported", "30.3.1,30.15"];
@zork code["C085", error, "Unknown syscall number", "30.15"];
@zork code["C086", error, "Malformed sigIL: the backend cannot read its input", "29.3.1,30.15"];
@zork code["C087", error, "Error in C compiled by sigcc ('internc', or the C a header module compiles)", "26.10"];

// ── D (driver) ──
@zork code["D001", retired, "(retired: module path depth is no longer limited)", ""];
@zork code["D024", error, "Duplicate namespace declaration", "18.5.5,18.5.7,18.6.1"];
@zork code["D039", error, "Module or embedded file not found ('use', '@embedFile'; lists the search paths tried)", "18.5.7,18.6.1,18.13"];
@zork code["D040", error, "C header not found, or failed to preprocess/parse under 'use header'", "26.10"];
@zork code["D041", error, "Failed to load or write the file", ""];
@zork code["D042", error, "Source registry exhausted (too many spliced module files)", ""];
@zork code["D043", error, "Invalid build file ('build.sig'): unknown property or action, bad value, missing source, or a 'build'/'link' declaration outside a build file", "24.3,24.4,24.6.1"];
@zork code["D044", error, "Unknown or duplicate build target", "24.4,24.6.2,24.11"];
@zork code["D045", error, "Build graph cycle", "24.5,24.6.1,24.11"];
@zork code["D046", error, "Unsupported build or target configuration ('os', 'compiler', 'backend', 'linker', 'SIGMA.toml' target)", "24.4,24.7,24.11"];
@zork code["D047", error, "Invalid 'SIGMA.toml' (syntax, or a setting of the wrong kind)", "24.2,24.11,27.13.1"];
@zork code["D048", error, "A build target failed to compile or link, or one of its steps failed", "24.5,24.6.1,24.11"];
@zork code["D049", error, "Initialization cycle: two modules on an import cycle both initialize at run time", "18.2.2,18.6,18.13"];
@zork code["D050", error, "A build step succeeded without writing one of its declared outputs", "24.6.1,24.11"];
@zork code["D051", error, "Unknown toolchain-context query, or a tool that cannot answer one", "22.5,22.14"];
@zork code["D052", error, "Per-file build setting conflict (two sources set one key differently), or an unknown or malformed per-file setting (Section 24.12)", "24.11,24.12"];
@zork code["D053", error, "A backend tool cannot do its job: an unknown option or target, an input or output it cannot open, or a program it runs (the assembler, the compiler proper) that cannot start or fails (Section 30.15)", "30.15"];
@zork code["D054", error, "The compiler itself crashed (killed by a signal) while compiling a module: an internal error. The module's map is kept and the message gives the command that reproduces it (Section 24.5)", "24.5"];

// ── R (runtime) ──
@zork code["R001", error, "Bounds check failure", "2.2.3,2.2.4,5.15"];
@zork code["R002", error, "Null pointer dereference", "13.5,23.20,27.3"];
@zork code["R003", error, "Union tag mismatch (an 'as' cast on a union)", "5.15,12.6,23.3"];
@zork code["R004", error, "Segmentation fault / memory access violation (reserved: a planned crash handler, Appendix D.2)", "D.2.8"];
@zork code["R005", error, "Use-after-free (reserved: planned debug malloc, Appendix D.2; unreachable from safe code, Section 5.10)", "5.10,D.2.6"];
@zork code["R006", error, "Double free (reserved: planned debug malloc, Appendix D.2; unreachable from safe code, Section 5.10)", "5.10,D.2.6"];
@zork code["R007", error, "Buffer overflow (reserved: planned debug malloc, Appendix D.2)", "D.2.6"];
@zork code["R008", error, "Alignment check failure", "27.3,27.10,29.4.10"];
@zork code["R009", error, "Division by zero: integer '/' or '%' with a zero divisor (the signed 'MIN / -1' is R010)", "6.3,31.3,31.10"];
@zork code["R010", error, "Arithmetic overflow (checked)", "2.2.3,6.3,31.3"];
@zork code["R011", error, "Contract violated at runtime (pre/post/invariant check failed)", "5.15,17.12,23.10"];
@zork code["R012", error, "Explicit 'panic[...]' reached", "23.9"];
@zork code["R013", error, "Cast range check failed ('as' on a value that does not fit the target type)", "3.3.2,7.3,7.4"];

// ── W (warnings) ──
@zork code["W001", warning, "Limit loop without a condition (unbounded)", ""];
@zork code["W002", warning, "Halt with a message argument is deprecated", ""];
@zork code["W003", warning, "Duplicate value in a match case arm", ""];
@zork code["W004", retired, "(retired: '::' is the module separator, Section 18.5.1)", "18.5.1"];
@zork code["W005", retired, "(retired: 'qword[]' is gone; the compiler reads 'deref[p]' or 'deref[p, i64]', and the old spelling is C020)", "6.8.2"];
@zork code["W006", warning, "Float literal truncated to 'f32' (single precision)", "4.4.2"];
@zork code["W007", retired, "(retired: 'bool' never converts to an integer implicitly; use 'as')", ""];
@zork code["W008", warning, "''t'' bound to 'u8' is deprecated; use 'b't'' for raw bytes", "4.4.4"];
@zork code["W009", warning, "Backtick strings in '@asm' are deprecated", "4.7"];
@zork code["W010", retired, "(retired: untyped 'var' fields were removed; see Chapter 14)", ""];
@zork code["W011", retired, "(retired: sign changes are never implicit)", ""];
@zork code["W012", warning, "Array decay loses length", "3.3.5,6.10,6.15"];
@zork code["W013", warning, "Self-reference in assignment (LHS and RHS share a variable)", "8.8,8.11"];
@zork code["W014", warning, "Pointer comparison ignores metadata", "6.5,6.15"];
@zork code["W015", warning, "Explicit typed dereference ('deref[ptr, T]')", "2.2.1,6.8,6.15"];
@zork code["W016", retired, "(retired: a non-'bool' condition is error S004)", ""];
@zork code["W017", retired, "(retired: sign changes are never implicit)", ""];
@zork code["W018", retired, "(retired: 'i64' to 'f64' requires 'as')", ""];
@zork code["W019", warning, "Complex to scalar discards the imaginary part", "7.5,7.8,7.11"];
@zork code["W020", warning, "Float narrowing overflow to infinity", "7.3,7.8,7.11"];
@zork code["W021", retired, "(retired: untyped 'var' slots were removed)", ""];
@zork code["W022", retired, "(retired: a program without 'main' is a valid no-op)", ""];
@zork code["W023", warning, "Shadowing an outer declaration", "19.3.1,19.7,19.11"];
@zork code["W025", warning, "Argument side effects overlap with other arguments", "11.9,11.13"];
@zork code["W026", warning, "Expression statement with no side effects (value discarded)", "10.2,10.11,10.24"];
@zork code["W027", warning, "Unreachable code after 'return' / 'halt'", "10.15,10.24"];
@zork code["W028", warning, "Unsafe FFI call without '#[unsafe_ffi]'", "26.4,26.9,26.10"];
@zork code["W029", warning, "'debug::assert' disabled in release (reserved: planned 'std::debug', Appendix D.2)", ""];
@zork code["W030", warning, "Public symbol without 'export' or doc comment", "20.11"];
@zork code["W031", warning, "Runtime contract check inserted (informational, '-Z report-checks')", "17.13,17.14"];
@zork code["W032", warning, "Contract disabled by '@unsafe contract_off'", "17.14"];
@zork code["W033", retired, "(retired: 'rawslice[T]' is 'ptr[T]', so no length is retained and the compiler does not warn)", "3.3.5,6.15"];
@zork code["W034", warning, "A function-like macro, or the C a header defines, could not be compiled for import ('use \"x.h\"')", "26.4.3,26.10"];
@zork code["W035", warning, "Catch-all 'catch[value]' swallows an error without inspecting it (informational)", "23.6.1"];
@zork code["W036", warning, "Inferred error set ('T!_') used in a 'public' function; an explicit errset is recommended for API stability", "23.4.3"];
@zork code["W037", warning, "Function compiled with '#[unchecked]': its unproven bounds checks are removed (informational, '-Z report-checks')", "27.1,27.5.1,27.10"];
@zork code["W038", warning, "Owned place overwritten while it may still hold a block (the old block leaks)", "5.10"];
@zork code["W039", warning, "Match arm after a catch-all pattern (unreachable), or an ALL-CAPS binding pattern that names no constant (a misspelled constant binds)", "10.9.1"];
@zork code["W040", warning, "Bidirectional control character in a comment or string (it can make the code read differently from what it is)", "28.7"];
@zork code["W041", warning, "Warning from sigcc about C compiled for a Sigma program", "26.10"];
@zork code["W042", warning, "Call to a function marked '@zork deprecated[...]' (the declaration's message is the fix)", "23.21.1"];

// ── H (Haul) ──
@zork code["H001", error, "Version conflict (unresolved)", "D.1.9,D.1.12"];
@zork code["H002", error, "Registry unavailable / network error", "D.1.12"];
@zork code["H003", error, "Package not found in registry", "D.1.12"];
@zork code["H004", error, "Invalid 'HAUL.toml' syntax", "D.1.12"];
@zork code["H005", error, "Lock file out of date (run 'haul update' or 'haul lock')", "D.1.12"];
@zork code["H006", error, "Authentication failure (publishing)", "D.1.12"];
@zork code["H007", error, "Circular dependency detected", "D.1.12"];

// ── K (linker (sigld)) ──
@zork code["K001", error, "Duplicate symbol: two strong definitions of one global", ""];
@zork code["K002", error, "Undefined symbol (a strong reference that no input or archive member defines)", ""];
@zork code["K005", error, "Unsupported relocation type for the target", ""];
@zork code["K006", error, "Relocation out of range (the value does not fit the instruction or data field)", ""];
@zork code["K007", error, "RISC-V PCREL_LO12 relocation without a matching PCREL_HI20", ""];
@zork code["K009", error, "ARM-to-Thumb branch needs an interworking veneer (ARMv4T has no BLX)", ""];
@zork code["K010", error, "Cannot open, read or find an input file or '-l' library", ""];
@zork code["K011", error, "Not a relocatable ELF object or archive, or an unsupported machine or byte order", ""];
@zork code["K012", error, "Malformed object: a table or section lies beyond the end of the file", ""];
@zork code["K013", error, "Machine mismatch between inputs", ""];
@zork code["K014", retired, "(retired) Thread-local storage is not supported (sigld links TLS now)", ""];
@zork code["K015", error, "GOT reference to a local symbol", ""];
@zork code["K016", warning, "(warning) Entry symbol not found; the entry defaults to the start of '.text'", ""];
@zork code["K017", error, "Bad command line: unknown option, missing argument, malformed '--section-start'", ""];
@zork code["K020", error, "Too many program headers", ""];
@zork code["K021", error, "Cannot create, size, map or rename the output file", ""];
@zork code["K022", error, "Internal: more dynamic relocations than '.rela.dyn' reserved (static PIE)", ""];
@zork code["K030", error, "Cannot open the linker script", ""];
@zork code["K031", error, "Linker script syntax error or unsupported command", ""];
@zork code["K032", error, "Linker script expression names an undefined symbol", ""];
@zork code["K033", error, "Output section overflows its memory region", ""];
@zork code["K099", error, "Out of memory", ""];
@zork code["K900", warning, "(note) '--gc-sections' summary: bytes removed", ""];
@zork code["K901", warning, "(note) Incremental relinking fell back to a full link, and why", ""];
@zork code["K902", warning, "(note) Incremental relink: changed inputs, moved globals, inputs relocated again", ""];
@zork code["K903", warning, "(note) ARM long-branch veneer added", ""];

// ── N (sigc nit lints) ──
@zork code["N001", warning, "The same expression on both sides of a comparison, a logical operator, '-', '^^', '&' or '/'", "27.13"];
@zork code["N002", warning, "A place assigned its own value ('set x = x')", "27.13"];
@zork code["N003", warning, "An unsigned value compared with zero in a way that is always true or always false", "27.13"];
@zork code["N004", warning, "An 'if' with an empty body and no 'else'", "27.13"];
@zork code["N005", warning, "An 'if' or 'limit' condition that is a constant ('true', '1 == 1')", "27.13"];
@zork code["N006", warning, "Two 'io::out' / 'io::print' statements in a row, on one line or on consecutive lines", "27.13"];
@zork code["N007", warning, "A comparison with 'true' or 'false'", "27.13"];
@zork code["N008", warning, "An 'if' / 'else' whose branches return 'true' and 'false'", "27.13"];
@zork code["N009", warning, "An 'if' whose whole body is another 'if', neither with an 'else'", "27.13"];
@zork code["N010", warning, "A bare 'return;' as a function's last statement", "27.13"];
@zork code["N011", warning, "A function with more parameters than '[nit.config] too-many-params' (default 7)", "27.13"];
@zork code["N012", warning, "A 'limit' loop with no condition and no 'break', 'return' or 'halt' in it", "27.13"];
@zork code["N013", warning, "A public function without a comment above it", "20.10,27.13"];
@zork code["N014", warning, "An 'else' after an 'if' body that always returns, breaks or continues", "27.13"];
@zork code["N015", warning, "A public unsafe function without a '// unsafe: <reason>' line directly above it, or such a line above anything else", "27.13"];
@zork code["N016", warning, "A public unsafe function that '[nit.config] public-unsafe' does not list, or a listed one that is gone", "27.13"];
@zork code["N017", warning, "Arithmetic mixed into a shift or a bitwise operator without parentheses", "27.13"];
@zork code["N018", warning, "A shift by the width of its operand's type or more", "27.13"];
@zork code["N019", warning, "A C function given a buffer and a byte count larger than the buffer", "27.13"];
@zork code["N020", warning, "A statement after a 'return', 'break', 'continue', 'halt' or a block that always leaves", "27.13"];
@zork code["N021", warning, "A binding that hides an outer pointer, slice or address of the same name", "27.13"];
@zork code["N022", warning, "The result of a C function (sigcc, a C header) thrown away", "27.13"];
@zork code["N023", warning, "An allocation bound to a local that is never freed, returned, stored or passed on", "27.13"];
@zork code["N024", warning, "An address from an allocation used before it is compared with 0 or null", "27.13"];
@zork code["N025", warning, "An '@asm' body that returns ('ret') after writing a callee-saved register it did not save", "27.13"];
@zork code["N026", warning, "A store or array of more than 64 bytes copied into a new binding inside a loop ('expr y = x;')", "27.13"];
@zork code["N027", warning, "A heap allocation that runs on every iteration of a loop", "27.13"];
@zork code["N028", warning, "A value converted with 'as' to the type it already has", "27.13"];
@zork code["N029", warning, "A C library function called where Sigma's standard library has the native construct", "27.13"];
@zork code["N030", warning, "A local binding that is never read", "27.13"];
@zork code["N031", warning, "A 'use' name that nothing in the module refers to", "27.13"];
@zork code["N032", warning, "An integer literal other than -1, 0, 1 and 2 inside a function body", "27.13"];
@zork code["N033", warning, "A function with more decision points than '[nit.config] cyclomatic-complexity' (default 25)", "27.13"];
@zork code["N034", warning, "An 'else' branch that always exits while the 'if' branch can continue", "27.13"];
@zork code["N035", warning, "An '@unsafe { }' block in which nothing needs unsafe", "27.13"];
@zork code["N036", warning, "A field read through 'deref[bitcast[p +% OFFSET, rawptr], T]' with a constant offset", "27.13"];
@zork code["N037", warning, "Blocks nested deeper in a function than '[nit.config] max-nesting' (default 5)", "27.13"];

// ── E (fatal internal) ──
@zork code["E034", fatal, "Type inference failed (an 'unknown' type remained unresolved)", "4.8.2"];
@zork code["E035", fatal, "Internal error in the sigIL backend: a check inside sigil failed. The report names the function, keeps a copy of the input and gives the command that reproduces it (Section 30.15)", "29.3.1,30.15"];
