[
  (block)
  (declaration_block)
  (c_block)
  (match_expression)
  (parameter_list)
  (arguments)
  (array_expression)
  (use_declaration)
] @indent.begin

["}" "]" ")"] @indent.branch @indent.end

[(line_comment) (block_comment) (string)] @indent.ignore
