(function_declaration body: (block) @function.inside) @function.around
(closure_expression body: (block) @function.inside) @function.around
(store_declaration body: (declaration_block) @class.inside) @class.around
(parameter) @parameter.inside
(line_comment) @comment.inside
(block_comment) @comment.inside
(line_comment)+ @comment.around
(block_comment) @comment.around
