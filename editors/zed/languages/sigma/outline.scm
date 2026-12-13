(function_declaration
  (modifiers)? @context
  ["func" "op" "predicate" "pred"] @context
  name: (identifier) @name) @item

(store_declaration
  ["store" "union" "errset" "interface" "constraint"] @context
  name: (identifier) @name) @item

(type_declaration "type" @context name: (identifier) @name) @item
(const_declaration "const" @context name: (identifier) @name) @item
