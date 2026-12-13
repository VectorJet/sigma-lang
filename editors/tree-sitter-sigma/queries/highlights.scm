; Sigma highlights (nvim-treesitter / Helix / Zed capture names).
; Later patterns win in Neovim; Helix and Zed take the first match, so the
; specific captures come first.

(shebang) @keyword.directive
(line_comment) @comment
(block_comment) @comment

; ---- definitions -------------------------------------------------------

(function_declaration name: (identifier) @function)
(store_declaration name: (identifier) @type)
(store_declaration kind: (_) @type)
(type_declaration name: (identifier) @type)
(type_parameter name: (identifier) @type)
(const_declaration name: (identifier) @constant)
(field_declaration name: (identifier) @property)
(parameter name: (identifier) @variable.parameter)
(over_clause name: (identifier) @variable)
(binding_declaration name: (identifier) @variable)
(hook when: (identifier) @keyword)

; ---- calls and fields --------------------------------------------------

(apply_expression target: (identifier) @function.call)
(apply_expression target: (path (identifier) @function.call .))
(apply_expression target: (field_expression field: (identifier) @function.method.call))
(field_expression field: (identifier) @property)

; ---- attributes and raw bodies -----------------------------------------

(attribute "@" @attribute)
(attribute_name) @attribute
(decl_statement "@decl" @attribute)
(hash_attribute) @attribute
(raw_block "@" @keyword.directive)
(architecture) @label
(c_text) @embedded

; ---- types -------------------------------------------------------------

(primitive_type) @type.builtin
(type (identifier) @type)
(sized_type (identifier) @type)
(return_type "return" @keyword.return)
(path head: (identifier) @module)

((identifier) @constant
  (#match? @constant "^[A-Z][A-Z0-9_]+$"))
((identifier) @type
  (#match? @type "^[A-Z]"))

(identifier) @variable

; ---- literals ----------------------------------------------------------

(number) @number
(float) @number.float
(boolean) @boolean
(null) @constant.builtin
(char) @character
(byte) @character
(escape_sequence) @string.escape
[(string) (raw_string) (c_string) (f_string)] @string
(interpolation ["{" "}"] @punctuation.special)
(wildcard_pattern) @variable.builtin

; ---- keywords ----------------------------------------------------------

["func" "op" "predicate" "pred" "closure"] @keyword.function
["store" "union" "errset" "interface" "constraint" "type" "foreign"] @keyword.type
["expr" "mut" "const" "set"] @keyword
["use" "from" "header"] @keyword.import
["if" "elif" "else" "match"] @keyword.conditional
["limit" "over" "until" "to" "step" "reverse" "break" "continue"] @keyword.repeat
["return" "halt"] @keyword.return
["defer" "errdefer"] @keyword
["export" "public" "private" "internal" "pure" "readonly" "isolated"
 "noescape" "inout" "own" "unsafe" "comptime"] @keyword.modifier
["mode" "syntax" "internc" "asm" "sigil" "sizeof"] @keyword.directive
["and" "or" "nor" "xor" "not" "addr" "deref" "as"] @keyword.operator

; ---- operators and punctuation -----------------------------------------

[
  "=" "+=" "-=" "*=" "/=" "%=" "&=" "|=" "^=" "<<=" ">>=" "++=" "+%=" "-%="
  "*%=" "+|=" "-|=" "*|="
  "+" "-" "*" "/" "%" "^" "**" "++" "+%" "-%" "*%" "+|" "-|" "*|"
  "==" "!=" "<" "<=" ">" ">=" "<<" ">>" "<<|" ">>|"
  "&" "|" "^^" "&&" "||" "!" "~" "?" ".." "..." "=>" "->"
] @operator

["(" ")" "[" "]" "{" "}"] @punctuation.bracket
["," ";" ":" "::" "."] @punctuation.delimiter
