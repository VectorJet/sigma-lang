# Grammar

This is the syntax the current compiler accepts, in compact EBNF. `{ x }`
means zero or more, `[ x ]` means optional, and `|` separates alternatives.
Semantic rules are in the section named after each construct.

## Lexical

```text
file        = { item } ;
item        = use | mode | const | global | type-alias | store | errset
            | func | op | pred | foreign | internc | computime-func
            | attribute item | timeline | defaults | constraint ;
```

```text
comment     = "//" ... newline | "/*" { ... | comment } "*/" ;
ident       = ( letter | "_" ) { letter | digit | "_" } ;
integer     = decimal | "0x" hex | "0b" binary ;
float       = digits "." digits [ exponent ] | digits exponent ;
string      = '"' { byte | escape } '"' ;
fstring     = 'f"' { byte | "{" expr "}" | "{{" | "}}" } '"' ;
char        = "'" scalar "'" ;
escape      = "\\n" | "\\t" | "\\r" | "\\0" | "\\\\" | '\\"' | "\\x" hex hex ;
attribute   = "#[" ident [ "(" ... ")" ] "]" ;
```

## Items

```text
use         = "use" "[" ( path | ident "from" path ) [ "with" effects ] "]" ";" ;
effect      = "effect" ident ( "=" "[" effects "]" ";" | "{" { [ "abort" ] op-decl } "}" ) ;
effects     = path { "," path } ;
handle      = "handle" block "with" "{" { arm } "}" ;
arm         = path "." ident "[" [ ident { "," ident } ] "]" "=>" block "," ;
resume      = "resume" [ expr ] ";" ;
mode        = "mode" "[" ident "]" ";" ;
const       = "const" ident [ ":" type ] "=" expr ";" ;
global      = ( "expr" | "mut" ) ident [ ":" type ] [ "=" expr ] ";" ;
type-alias  = "type" ident [ "[" ident { "," ident } "]" ] "=" type ";" ;
store       = "store" [ "[" constraint { "," expr } "]" ] ident
              [ "[" ident { "," ident } "]" ] "{" { member } "}" ;
member      = [ "mut" ] ident ":" type [ "=" expr ] ";"
            | op
            | variant ;
variant     = ident [ "[" type { "," type } "]" ] [ "=" integer ] ";" ;
errset      = "errset" ident "{" variant { variant } "}" ;
func        = { modifier } "func" ident [ "[" ident { "," ident } "]" ]
              "[" [ param { "," param } ] "]" [ "return" "[" type "]" ] body ;
op          = { modifier } "op" ident [ "[" ident { "," ident } "]" ]
              "[" param { "," param } "]" [ "return" "[" type "]" ] body ;
param       = ident ":" [ mode ] type ;
mode        = "noescape" | "inout" | "own" ;
body        = block | "=" "@asm" target block | "=" "@sigil" block ;
pred        = ( "pred" | "predicate" ) ident "[" param "]" "=" expr ";" ;
foreign     = "foreign" '"C"' "{" { func-decl } "}" ;
op-decl     = "op" ident "[" [ param { "," param } ] "]" [ "return" "[" type "]" ] ";" ;
func-decl   = "func" ident "[" [ param { "," param } ] "]"
              [ "return" "[" type "]" ] ";" ;
internc     = "internc" "{" C-source "}" ;
computime-func = "@comptime" func ;
modifier    = "pure" | "readonly" | "isolated" | "export" | "private"
            | "public" | "unsafe" | "effect" "[" effects "]" ;
```

## Types

```text
type        = path | meta-type | pointer-type | array-type | slice-type
            | func-type | closure-type | union-type | optional
            | refined-type | "(" type ")" ;
pointer-type= "ptr" "[" type "]" | "*" type | "rawptr" "[" type "]"
            | "voidptr" | "own" "ptr" "[" type "]" ;
array-type  = "array" "[" type "," expr { "," expr } "]" ;
slice-type  = [ "mut" ] "slice" "[" type "]" | "rawslice" "[" type "]" ;
func-type   = "func" "[" [ type { "," type } ] "]" "return" "[" type "]" ;
closure-type= "closure" "[" [ type { "," type } ] "]" "return" "[" type "]" ;
union-type  = type "|" type { "|" type } ;
optional    = "?" type ;
refined-type= ident "[" type "]" | ident type ;
meta-type   = "num" | "word" | "logical" | "array" | "container"
            | "mathematical" | "aggregate" | "callable" | "ptr"
            | "union" | "variable" | "meta" ;
```

## Statements

```text
block       = "{" { statement } "}" ;
statement   = decl | set | if | limit | over | guard | match | return
            | break | continue | halt | defer | errdefer | expr ";"
            | block ;
decl        = ( "expr" | "mut" ) ident [ ":" type ] [ "=" expr ] ";" ;
set         = "set" place ( "=" | "+=" | "-=" | "*=" | "/=" | "%="
            | "&=" | "|=" | "^^=" | "<<=" | ">>=" ) expr ";" ;
if          = "if" "[" expr "]" block { "elif" "[" expr "]" block }
              [ "else" block ] ";" ;
limit       = "limit" [ "[" init "]" ] "[" expr "]" [ "[" step "]" ] block ;
init        = ident "=" expr ;
step        = place ( "=" | "+=" | "-=" | "*=" ) expr ;
over        = "over" "[" ident "=" expr ( "to" | "until" ) expr "]" block ;
guard       = "guard" "[" expr "]" "else" block ";" ;
match       = "match" expr "{" arm { "," arm } "," "}" ;
arm         = pattern "=>" expr ;
return      = "return" [ expr ] ";" ;
defer       = "defer" statement ;
errdefer    = "errdefer" statement ;
```

## Expressions

```text
expr        = assign | "if" ... | "match" ... ;   // if/match are statements
assign      = logic-or ;
logic-or    = logic-and { "||" logic-and } ;
logic-and   = bit-or { "&&" bit-or } ;
bit-or      = bit-xor { "|" bit-xor } ;
bit-xor     = bit-and { "^^" bit-and } ;
bit-and     = equality { "&" equality } ;
equality    = compare { ( "==" | "!=" ) compare } ;
compare     = shift { ( "<" | ">" | "<=" | ">=" ) shift } ;
shift       = additive { ( "<<" | ">>" ) additive } ;
additive    = multiplicative { ( "+" | "-" ) multiplicative } ;
multiplicative = power { ( "*" | "/" | "%" ) power } ;
power       = unary [ "^" power ] ;
unary       = ( "-" | "!" | "~" | "addr" | "deref" ) unary | postfix ;
postfix     = primary { "[" index-list "]" | "." ident | "as" type } ;
primary     = literal | path | "(" expr ")" | array-literal | tuple-literal
            | closure | fstring | "addr" "[" expr "]" | "deref" "[" expr [ "," type "]" "]" ;
index-list  = expr { "," expr } | [ expr ] ( ".." | "until" | ":" ) [ expr ] ;
```

## Patterns

```text
pattern     = "_" | literal | tuple-pattern | range | alternative
            | ident [ "[" ident { "," ident } "]" ] | type ;
tuple-pattern = "(" pattern { "," pattern } ")" ;
range       = expr ".." expr ;
alternative = pattern "|" pattern ;
```

> **Note.** `if` and `match` are statements, not expressions. A block arm
> has no value. `++` and `**` are not array operators in the current
> compiler. The grammar describes implemented syntax; planned forms are in
> the book's Appendix D.
