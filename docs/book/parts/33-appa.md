# Appendix A: Error and Warning Codes

Diagnostics are namespaced by phase: `P` (parser), `S` (semantic),
`C` (codegen), `D` (driver / module splicer), `L` (lexer), `R` (runtime),
`K` (linker, `sigld`), `N` (lint, `sigc nit`), `E` (fatal internal), and
`W` (warning); `H` is reserved for the planned package manager. This appendix consolidates every code defined in the
chapters of this book, plus those carried over from the assembly
implementation.

## A.1 Lexer codes (L)

| Code | Description |
|---|---|
| L001 | Lexer buffer overflow; source file too large |
| L002 | Unterminated string literal |
| L003 | Unterminated block comment |
| L004 | Invalid character in source |
| L005 | Unknown escape sequence |
| L006 | Malformed `\xNN` hex escape |
| L007 | Malformed number: letters run into its digits (`2name`, `12abc`); identifiers cannot start with a digit and literal suffixes are reserved |
| L008 | Malformed float literal: a second decimal point (`1.2.3`) |
| L009 | Radix prefix with no digits (`0x`, `0b`, `0o`, `0x_`) |
| L010 | Digit the literal's radix does not have (`0b102`, `0o89`, `0x1g`) |
| L011 | Misplaced digit separator: `_` goes between two digits or right after a radix prefix (`42_`, `4__2`, `1._5`, `1.5_e2`, `1e_2`) |
| L012 | Exponent with no digits (`1e`, `1e+`, `1.5e-`) |
| L013 | Character literal that is not one character (`''`, `'ab'`), or byte literal that is not one byte (`b''`, `b'ab'`, `b'Ā'`) |
| L014 | Invalid UTF-8 in source (stray continuation byte, truncated or overlong sequence, surrogate, beyond U+10FFFF) |
| L015 | Incomplete escape: a backslash at the end of a line (Sigma has no line continuation) or of the file |
| L016 | Character that cannot be part of an identifier (not XID_Start / XID_Continue, Unicode UAX #31) |
| L017 | Invisible or space-like character (zero-width space, no-break space, byte order mark past the start), bidirectional control outside comments and strings, or a bare carriage return line ending |
| L018 | Malformed interpolated string: a `{` with no `}`, a single `}`, an empty `{}`, or a format spec, not yet supported (Section 4.6.1) |

## A.2 Parser codes (P)

| Code | Description |
|---|---|
| P001 | Syntax error (general parse failure) |
| P002 | Unexpected end of file |
| P003 | Unclosed delimiter (missing bracket/brace/paren) |
| P031 | Compile-time evaluation failure in a constant expression: undefined name, division by zero, overflow, or a dimension that is not a compile-time constant |
| P036 | Reserved keyword used as an identifier |
| P037 | A syntax extension's form does not match its pattern (a literal token is missing, or a procedural form's parse function does not find a token or leaves tokens unread), or its word is already a keyword (Section 22.17) |
| P038 | The compile-time keyword written without its `@`: `comptime func`, `comptime { }` or `comptime on[...]` instead of `@comptime ...` (Section 22.1) |
| P039 | A `@decl` sentence that sigdecl's grammar cannot read: not a declaration, definition or condition, or a word outside its word list (Section 23.22) |
| P040 | The unsafe keyword written without its `@`: `unsafe { }`, `unsafe func` or `unsafe op` instead of `@unsafe ...` (Section 5.15) |

## A.3 Semantic codes (S)

| Code | Description |
|---|---|
| S004 | Binary/bitwise expression type mismatch (operands not assignable) |
| S005 | Binding initializer not assignable to the declared type (including a literal out of the type's range) |
| S006 | Type mismatch in a constrained context: return type, deref of `void`, ambiguous `null` assignment, `void` as a union variant, or an implicit conversion that requires `as` |
| S007 | Call argument type mismatch |
| S008 | Call argument count mismatch |
| S009 | Cannot mutate an immutable binding |
| S010 | `break` or `continue` used outside a loop |
| S011 | Assignment type mismatch: the value is not assignable to the target place (variables, store fields, field initializers, store op bodies) |
| S012 | Scoped pointer escape: return (outside the single-source rule or the `from` clause, Section 5.9.1), or a `from` clause naming no such parameter |
| S013 | Scoped pointer escape: store into a global |
| S014 | Scoped pointer escape: store through a deref (outside a same-root region store) |
| S015 | Scoped pointer escape: argument to a parameter that is neither `noescape` nor `inout` |
| S016 | Empty match statement (no cases, no default) |
| S017 | Use of a binding after its owned value was moved or freed |
| S018 | Use of a pointer after its root was invalidated (moved, freed, `take`/`swap` through it, or lent `inout`) |
| S019 | Exclusivity violation: an `inout` argument shares its root with another argument, is rooted at a `noescape` parameter, or `take`/`swap`/free goes through a `noescape` parameter |
| S020 | Illegal duplication or move of an owned value: copying an `own`, moving out of memory without `take`/`swap`, borrowing through an `own` in static storage, an `own closure` from a closure that has other holders, or `drop` of a closure that is not owned |
| S021 | Thread entry is not `isolated`, or captures a non-sendable value |
| S022 | A `store[region]` op releases memory through a `self` that is neither `inout` nor `own` |
| S023 | Read of a binding or field that is neither definitely initialized nor zero-valid |
| S037 | Typed `expr` bind type mismatch (e.g. `func` signature) |
| S038 | Cannot call a non-function field (e.g. `p.x[args]` where `x` is not a func) |
| S039 | Integer width exceeds available compiler resources (the compiler stops cleanly; widths are never rounded down) |
| S040 | *(retired: accessing a union payload without `match` or `as` is S004, and a mismatched `as` is S044)* |
| S041 | Non-exhaustive `match` (missing variants) |
| S042 | Duplicate variant arm in `match` |
| S043 | Integer nullable offset overflow |
| S044 | `as` cast on a union where the target variant is not in the union |
| S045 | Impure expression in a place index (side effects in a subscript) |
| S046 | Ambiguous `null` literal (no context, no explicit type) |
| S047 | Ambiguous function return type (multiple returns or missing return) |
| S048 | Recursive generic instantiation (infinite expansion) |
| S049 | Generic function used as a value without instantiation |
| S050 | Type parameter bound violation (e.g. calling `+` on `T: word`) |
| S051 | `main` defined in a functional module |
| S052 | Non-constant value in a CTE context (e.g. a `const` init depends on a runtime variable) |
| S053 | CTE recursion or operation limit exceeded |
| S054 | Impure function called in a CTE context |
| S055 | *(retired: an out-of-range `as` during folding is P031)* |
| S056 | Self-reference in a field initializer |
| S057 | Missing `return` / `halt` in a non-void function |
| S058 | `match` discriminant is `any` or `sym` (must be concrete) |
| S059 | Mismatched C ABI signature in a foreign declaration |
| S060 | `@comptime` function depends on a runtime value |
| S061 | Infinite recursion in `@comptime` evaluation |
| S062 | `@ast` block is malformed, or a generator returns something that is not code |
| S063 | Implicit capture without explicit capture list |
| S064 | Illegal borrow escape (borrow-capturing closure escapes defining scope) |
| S065 | Capture of invalid binding (name not in enclosing lexical scope) |
| S066 | Forbidden func/closure conversion (non-zero-capture closure to func) |
| S067 | Closure used in FFI context without explicit adapter |
| S068 | Non-ABI-compatible width in a `foreign` function (non-standard integer width) |
| S069 | Zero-width integer type (width must be positive) |

### A.3.1 sigIL verifier codes (S070-S079)

| Code | Description |
|---|---|
| S070 | sigIL dominance violation (use before def) |
| S071 | sigIL type mismatch |
| S072 | sigIL block missing terminator |
| S073 | sigIL phi node incomplete (missing predecessor) |
| S074 | sigIL load/store type mismatch |
| S075 | sigIL `chk` on a non-pointer |
| S076 | sigIL temporary used but never defined |
| S077 | sigIL block label defined twice in one function |
| S078 | sigIL `ret` does not match the function's declared return type |
| S079 | sigIL top-level name (function, data, type, const) defined twice |

### A.3.2 Contract codes (S080-S085)

| Code | Description |
|---|---|
| S080 | Contract condition is not a pure expression (it may call only functions annotated `pure`) |
| S081 | Provable contract violation at call site or in comptime evaluation |
| S082 | `old[]` used outside a postcondition |
| S083 | Invariant violated by construction (provable) |
| S084 | Unverifiable invariant without runtime check under `-Z deny-unchecked` |
| S085 | Loop invariant fails on entry (comptime-executed loop) |

### A.3.2a Meta-type codes (S086)

| Code | Scenario |
|---|---|
| S086 | A meta-type used where a concrete type is required (it cannot be instantiated, Section 1.2) |

### A.3.2b Refinement codes (S087)

| Code | Description |
|---|---|
| S087 | A value provably violates the refinement of the slot it is bound to (Section 2.3.3) |

### A.3.2c Control-flow codes (S088)

| Code | Description |
|---|---|
| S088 | `guard` failure block does not terminate on every path |

### A.3.3 Error handling codes (S090-S092, S096-S097, S099-S100)

| Code | Description |
|---|---|
| S090 | Invalid `?` propagation (function does not return a compatible Result/Option error type) |
| S091 | `option::unwrap` on a possibly-null Option without proof or an inserted runtime check |
| S092 | Unhandled `Err` produced during comptime evaluation |
| S096 | `catch` applied to a non-`Result`/non-`Option` type |
| S097 | Uncaught error variant in selective `catch` cannot propagate into the enclosing function's return type |
| S099 | Inferred error set is empty (the function has no error paths; use `return[T]` instead of `return[T!_]`) |
| S100 | Inferred error set is not assignable to the explicitly declared error type in `T!E` |

### A.3.4 Slice and range codes (S093)

| Code | Description |
|---|---|
| S093 | Invalid slice range provable at compile time: end below start − 1 (`a..a-1` is the empty slice), or a constant range outside a fixed-size array |

### A.3.5 Type structure and dependency codes (S094, S101-S102)

| Code | Description |
|---|---|
| S094 | Recursive store without indirection (a size cannot be computed) |
| S101 | Type alias refers to itself, directly or through other aliases (a recursive type must be a store) |
| S102 | Constant depends on its own value, directly or through other constants |

### A.3.6 Cast codes (S095)

| Code | Description |
|---|---|
| S095 | `as[truncate]` applied to a conversion that is not a truncation (float-to-integer, integer-to-float, complex conversion) |

### A.3.7 Zork declaration codes (S103-S104)

| Code | Description |
|---|---|
| S103 | Malformed `@zork` declaration or raise: an unknown form, a missing argument, a code that is not capital letters then digits, or a severity its `@zork code[...]` does not declare (Section 23.21) |
| S104 | `@zork[...]` raises a code no `@zork code[...]` declares, or a code is declared twice with different titles (Section 23.21) |

### A.3.8 `onerror` codes (S105)

| Code | Description |
|---|---|
| S105 | `onerror` in a function that does not return `T!E`, or an `onerror` body that would leave the scope itself (`return`, `?`, or `break`/`continue` out of the body) (Section 23.7.3) |

### A.3.9 Generator codes (S106, S109, S110)

| Code | Description |
|---|---|
| S106 | A `@placeholder` function that no `on[checked]` or `on[done]` listener defined (Section 22.16) |
| S109 | A generator's code is the wrong category for where it is spliced: an expression where declarations go, or declarations where an expression goes (Section 22.15) |
| S110 | `@comptime on[...]` names an event that is not `store`, `func`, `done` or `checked` (Section 22.16) |
| S111 | `make_store` / `make_enum` written without their `@` (Section 22.5.1) |
| S112 | A `@decl` spec and the declaration it describes disagree (Section 23.22) |
| S113 | A `@decl` block describes a function the module never defines (Section 23.22) |
| S114 | A SigScript (`.sigs`) file has top-level statements and also declares `func main`: its statements are the entry point (docs/internals/sigscript-syntax.md §2.2) |
| S115 | A SigScript module imports, directly or through a user module, a std module whose capability the script's `caps[...]` does not grant (docs/internals/sigscript-syntax.md §2.5) |
| S116 | `@unsafe`, `foreign`, `@asm` or `@sigil` in a SigScript file without the `unsafe` / `ffi` capability (§2.5) |
| S117 | `caps[...]` names a capability that does not exist (§2.5) |
| S124 | `return` used outside a function: module-level code (an initializer's block or `match` arm) has nothing to return from (Section 10.4) |

### A.3.10 Resource profile codes (S118-S123)

| Code | Description |
|---|---|
| S118 | `@profile[...]` names something that is not a profile, `public[...]` names no parameter of the function or appears in a named profile, or a named profile includes itself (Section 17.9.3) |
| S119 | A profiled function calls a function that does not promise its profile, or calls through a function value (Section 17.9.3) |
| S120 | A `no_alloc` function makes a closure whose environment goes on the heap (Section 17.9.3) |
| S121 | A `no_panic` function holds a trap path: `panic`, a runtime-checked contract, checked arithmetic, a possibly-zero divisor, an unproven index, a slice, or `as` on a union (Section 17.9.3) |
| S122 | A `no_recursion` or `bounded_stack` function calls itself or closes a call cycle (Section 17.9.3) |
| S123 | A `constant_time` function branches, loops, matches, indexes, divides or does checked arithmetic on a secret (Section 17.9.3) |

### A.3.11 Effect and handler codes (S125-S129)

| Code | Description |
|---|---|
| S125 | A function does more than its `effect[...]` clause declares (Section 17.9.4) |
| S126 | An effect with operations is used where no handler can be: it reaches `main`, or the use is a function value, a closure that may outlive the handler, or an operation that is not called (Section 17.9.5) |
| S127 | A handler's arms do not fit its effect: an operation without an arm or with two, wrong parameters, a path without `resume`, a `return` out of the arm, or a captured value moved (Section 17.9.5) |
| S128 | `resume` outside a handler's arm, in a closure inside one, or in a `defer` (Section 17.9.5) |
| S129 | An effect whose handler may abort is used where an abort cannot pass: in a function that does not declare it, in a closure, or in a `defer` (Section 17.9.5) |

## A.4 Codegen codes (C)

| Code | Description |
|---|---|
| C016 | Internal: null statement in a function body |
| C017 | Undeclared namespace |
| C018 | Unresolved operation |
| C020 | Undefined variable / unsupported built-in constant |
| C021 | *(retired: a program without `main` is a valid no-op)* |
| C022 | *(retired: a module without functions is valid)* |
| C023 | Duplicate function / duplicate `main` |
| C024 | *(retired: duplicate names are D024)* |
| C025 | Member access: bad base |
| C026 | Member access: too many arguments |
| C027 | Member access: array indexing error |
| C028 | Member access: variable is not a store |
| C029 | Member access: unknown field name |
| C031 | *(retired: compile-time division by zero is P031)* |
| C032-C035 | *(retired: diagnostics of the seed compiler's built-in variadic `io` forms; `io` is ordinary library code, Section 15.7)* |
| C036 | Store field / store global var is not public |
| C040 | Module member is not public |
| C041 | Failed to open the output file for writing |
| C042 | Import not allowed between these module modes |
| C043 | Cycle in the execution graph (contradictory ordering) |
| C044 | Execution hook restates an edge already in the timeline |
| C045 | `functional` root module without exactly one `timeline` |
| C046 | *(retired: an initialization cycle between modules is D049)* |
| C047 | Top-level executable statement in a `classic` or `functional` module |
| C048 | More than one `timeline` in a program |
| C051 | Unknown type (type lookup failed) |
| C060 | Undefined foreign symbol (link-time error) |
| C061 | Attempting to re-export a private symbol |
| C062 | Duplicate export name (two re-exports, or a re-export and a declaration, with the same name) |
| C063 | Module member accessed with `.`; write `module::member` (fix-it) |
| C064 | `::` after something that is not a module; use `.` (fix-it) |
| C065 | A glob use whose source is a module, not an enum or error set |
| C066 | Code of an imported module has an effect that its `with` does not grant (Section 18.5.8) |
| C067 | An import without `with` in a module that declares `defaults[capabilities]`, or a `with` on an import of variants (Section 18.5.8) |
| C080 | Unsupported sigIL op for the target architecture |
| C081 | Register allocation failed (too many live temporaries) |
| C082 | Frame size exceeds the architecture limit |
| C083 | Unaligned load/store (on strict-alignment targets) |
| C084 | Dynamic `alloca` not supported |
| C085 | Unknown syscall number |
| C086 | Malformed sigIL: the backend cannot read its input |
| C087 | Error in C compiled by sigcc (`internc`, or the C a header module compiles) |

## A.5 Driver / module splicer codes (D)

| Code | Description |
|---|---|
| D001 | *(retired: module path depth is no longer limited)* |
| D024 | Duplicate namespace declaration |
| D039 | Module or embedded file not found (`use`, `@embedFile`; lists the search paths tried) |
| D040 | C header not found, or failed to preprocess/parse under `use header` |
| D041 | Failed to load or write the file |
| D042 | Source registry exhausted (too many spliced module files) |
| D043 | Invalid build file (`build.sig`): unknown property or action, bad value, missing source, or a `build`/`link` declaration outside a build file |
| D044 | Unknown or duplicate build target |
| D045 | Build graph cycle |
| D046 | Unsupported build or target configuration (`os`, `compiler`, `backend`, `linker`, `SIGMA.toml` target) |
| D047 | Invalid `SIGMA.toml` (syntax, or a setting of the wrong kind) |
| D048 | A build target failed to compile or link, or one of its steps failed |
| D049 | Initialization cycle: two modules on an import cycle both initialize at run time |
| D050 | A build step succeeded without writing one of its declared outputs |
| D051 | Unknown toolchain-context query, or a tool that cannot answer one |
| D052 | Per-file build setting conflict (two sources set one key differently), or an unknown or malformed per-file setting (Section 24.12) |
| D053 | A backend tool cannot do its job: an unknown option or target, an input or output it cannot open, or a program it runs (the assembler, the compiler proper) that cannot start or fails (Section 30.15) |
| D054 | The compiler itself crashed (killed by a signal) while compiling a module: an internal error. The module's map is kept and the message gives the command that reproduces it (Section 24.5) |
| D055 | Unknown setting in a `SIGMA.toml` table the toolchain owns, or in a table one letter from it (warning): it has no effect (Section 24.2) |

## A.6 Runtime codes (R)

| Code | Description |
|---|---|
| R001 | Bounds check failure |
| R002 | Null pointer dereference |
| R003 | Union tag mismatch (an `as` cast on a union) |
| R004 | Segmentation fault / memory access violation (reserved: a planned crash handler, Appendix D.2) |
| R005 | Use-after-free (reserved: planned debug malloc, Appendix D.2; for `@unsafe` and foreign code, Section 5.10) |
| R006 | Double free (reserved: planned debug malloc, Appendix D.2; for `@unsafe` and foreign code, Section 5.10) |
| R007 | Buffer overflow (reserved: planned debug malloc, Appendix D.2) |
| R008 | Alignment check failure |
| R009 | Division by zero: integer `/` or `%` with a zero divisor (the signed `MIN / -1` is R010) |
| R010 | Arithmetic overflow (checked) |
| R011 | Contract violated at runtime (pre/post/invariant check failed) |
| R012 | Explicit `panic[...]` reached |
| R013 | Cast range check failed (`as` on a value that does not fit the target type) |

## A.7 Warnings (W)

| Code | Description |
|---|---|
| W001 | Limit loop without a condition (unbounded) |
| W002 | Halt with a message argument is deprecated |
| W003 | Duplicate value in a match case arm |
| W004 | *(retired: `::` is the module separator, Section 18.5.1)* |
| W005 | *(retired: `qword[]` is gone; the compiler reads `deref[p]` or `deref[p, i64]`, and the old spelling is C020)* |
| W006 | Float literal truncated to `f32` (single precision) |
| W007 | *(retired: `bool` never converts to an integer implicitly; use `as`)* |
| W008 | `'t'` bound to `u8` is deprecated; use `b't'` for raw bytes |
| W009 | Backtick strings in `@asm` are deprecated |
| W010 | *(retired: untyped `var` fields were removed; see Chapter 14)* |
| W011 | *(retired: sign changes are never implicit)* |
| W012 | Array decay loses length |
| W013 | Self-reference in assignment (LHS and RHS share a variable) |
| W014 | Pointer comparison ignores metadata |
| W015 | Explicit typed dereference (`deref[ptr, T]`) |
| W016 | *(retired: a non-`bool` condition is error S004)* |
| W017 | *(retired: sign changes are never implicit)* |
| W018 | *(retired: `i64` to `f64` requires `as`)* |
| W019 | Complex to scalar discards the imaginary part |
| W020 | Float narrowing overflow to infinity |
| W021 | *(retired: untyped `var` slots were removed)* |
| W022 | *(retired: a program without `main` is a valid no-op)* |
| W023 | Shadowing an outer declaration |
| W025 | Argument side effects overlap with other arguments |
| W026 | Expression statement with no side effects (value discarded) |
| W027 | Unreachable code after `return` / `halt` |
| W028 | Unsafe FFI call without `#[unsafe_ffi]` |
| W029 | `debug::assert` disabled in release (reserved: planned `std::debug`, Appendix D.2) |
| W030 | Public symbol without `export` or doc comment |
| W031 | Runtime contract check inserted (informational, `-Z report-checks`) |
| W032 | Contract disabled by `@unsafe contract_off` |
| W033 | *(retired: `rawslice[T]` is `ptr[T]`, so no length is retained and the compiler does not warn)* |
| W034 | A function-like macro, or the C a header defines, could not be compiled for import (`use "x.h"`) |
| W035 | Catch-all `catch[value]` swallows an error without inspecting it (informational) |
| W036 | Inferred error set (`T!_`) used in a `public` function; an explicit errset is recommended for API stability |
| W037 | Function compiled with `#[unchecked]`: its unproven bounds checks are removed (informational, `-Z report-checks`) |
| W038 | Owned place overwritten while it may still hold a block (the old block leaks) |
| W039 | Match arm after a catch-all pattern (unreachable), or an ALL-CAPS binding pattern that names no constant (a misspelled constant binds) |
| W040 | Bidirectional control character in a comment or string (it can make the code read differently from what it is) |
| W041 | Warning from sigcc about C compiled for a Sigma program |
| W042 | Call to a function marked `@zork deprecated[...]` (the declaration's message is the fix) |

W024, which once proposed deprecating `var` fields, is retired along with
`var` itself: every store field names its type (Chapter 14).

## A.8 Haul codes (H)

The H codes are reserved for Haul, the planned package manager
(Appendix D.1). No current tool reports them.

| Code | Description |
|---|---|
| H001 | Version conflict (unresolved) |
| H002 | Registry unavailable / network error |
| H003 | Package not found in registry |
| H004 | Invalid `HAUL.toml` syntax |
| H005 | Lock file out of date (run `haul update` or `haul lock`) |
| H006 | Authentication failure (publishing) |
| H007 | Circular dependency detected |

## A.9 Lint codes (N)

`sigc nit`, the linter (Section 27.13), reports these, each with its lint's
badge (`warning[N008] nit[redundant-bool]`). Its level (allow, warn, deny)
comes from the lint's group, the project's nit rules (`nit.rules`, or the
`[nit]` table of `SIGMA.toml`, Section 24.2), and the command line; at deny level the report is an error. `sigc explain` takes a
lint's name or code.

| Code | Description |
|---|---|
| N001 | The same expression on both sides of a comparison, a logical operator, `-`, `^^`, `&` or `/` |
| N002 | A place assigned its own value (`set x = x`) |
| N003 | An unsigned value compared with zero in a way that is always true or always false |
| N004 | An `if` with an empty body and no `else` |
| N005 | An `if` or `limit` condition that is a constant (`true`, `1 == 1`) |
| N006 | Two `io::out` / `io::print` statements in a row, on one line or on consecutive lines |
| N007 | A comparison with `true` or `false` |
| N008 | An `if` / `else` whose branches return `true` and `false` |
| N009 | An `if` whose whole body is another `if`, neither with an `else` |
| N010 | A bare `return;` as a function's last statement |
| N011 | A function with more parameters than `[nit.config] too-many-params` (default 7) |
| N012 | A `limit` loop with no condition and no `break`, `return` or `halt` in it |
| N013 | A public function without a comment above it |
| N014 | An `else` after an `if` body that always returns, breaks or continues |
| N015 | A public unsafe function without a `// unsafe: <reason>` line directly above it, or such a line above anything else |
| N016 | A public unsafe function that `[nit.config] public-unsafe` does not list, or a listed one that is gone |
| N017 | Arithmetic mixed into a shift or a bitwise operator without parentheses |
| N018 | A shift by the width of its operand's type or more |
| N019 | A C function given a buffer and a byte count larger than the buffer |
| N020 | A statement after a `return`, `break`, `continue`, `halt` or a block that always leaves |
| N021 | A binding that hides an outer pointer, slice or address of the same name |
| N022 | The result of a C function (sigcc, a C header) thrown away |
| N023 | An allocation bound to a local that is never freed, returned, stored or passed on |
| N024 | An address from an allocation used before it is compared with 0 or null |
| N025 | An `@asm` body that returns (`ret`) after writing a callee-saved register it did not save |
| N026 | A store or array of more than 64 bytes copied into a new binding inside a loop (`expr y = x;`) |
| N027 | A heap allocation that runs on every iteration of a loop |
| N028 | A value converted with `as` to the type it already has |
| N029 | A C library function called where Sigma's standard library has the native construct |
| N030 | A local binding that is never read |
| N031 | A `use` name that nothing in the module refers to |
| N032 | An integer literal other than -1, 0, 1 and 2 inside a function body |
| N033 | A function with more decision points than `[nit.config] cyclomatic-complexity` (default 25) |
| N034 | An `else` branch that always exits while the `if` branch can continue |
| N035 | An `@unsafe { }` block in which nothing needs unsafe |
| N036 | A field read through `deref[bitcast[p +% OFFSET, rawptr], T]` with a constant offset |
| N037 | Blocks nested deeper in a function than `[nit.config] max-nesting` (default 5) |

## A.10 Fatal internal codes

| Code | Description |
|---|---|
| E034 | Type inference failed (an `unknown` type remained unresolved) |
| E035 | Internal error in the sigIL backend: a check inside sigil failed. The report names the function, keeps a copy of the input and gives the command that reproduces it (Section 30.15) |

## A.11 Linker codes (K)

`sigld`, the Sigma linker (`sigma/sigld`, written in Sigma), links ELF
objects and archives for amd64, arm64, rv64 and arm32 into static
executables, static PIEs and flat images. Its diagnostics use the same Zork protocol as the
compiler (banner `[Zork][Link]`, Chapter 23). Codes K900 and up are the notes
`sigld -v` prints about incremental relinking.

| Code | Description |
|---|---|
| K001 | Duplicate symbol: two strong definitions of one global |
| K002 | Undefined symbol (a strong reference that no input or archive member defines) |
| K005 | Unsupported relocation type for the target |
| K006 | Relocation out of range (the value does not fit the instruction or data field) |
| K007 | RISC-V PCREL_LO12 relocation without a matching PCREL_HI20 |
| K009 | ARM-to-Thumb branch needs an interworking veneer (ARMv4T has no BLX) |
| K010 | Cannot open, read or find an input file or `-l` library |
| K011 | Not a relocatable ELF object or archive, or an unsupported machine or byte order |
| K012 | Malformed object: a table or section lies beyond the end of the file |
| K013 | Machine mismatch between inputs |
| K014 | *(retired)* Thread-local storage is not supported (sigld links TLS now) |
| K015 | GOT reference to a local symbol |
| K016 | *(warning)* Entry symbol not found; the entry defaults to the start of `.text` |
| K017 | Bad command line: unknown option, missing argument, malformed `--section-start` |
| K020 | Too many program headers |
| K021 | Cannot create, size, map or rename the output file |
| K022 | Internal: more dynamic relocations than `.rela.dyn` reserved (static PIE) |
| K030 | Cannot open the linker script |
| K031 | Linker script syntax error or unsupported command |
| K032 | Linker script expression names an undefined symbol |
| K033 | Output section overflows its memory region |
| K099 | Out of memory |
| K900 | *(note)* `--gc-sections` summary: bytes removed |
| K901 | *(note)* Incremental relinking fell back to a full link, and why |
| K902 | *(note)* Incremental relink: changed inputs, moved globals, inputs relocated again |
| K903 | *(note)* ARM long-branch veneer added |
