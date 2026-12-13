(function_declaration) @local.scope
(closure_expression) @local.scope
(block) @local.scope

(parameter name: (identifier) @local.definition.parameter)
(binding_declaration name: (identifier) @local.definition.var)
(const_declaration name: (identifier) @local.definition.constant)
(over_clause name: (identifier) @local.definition.var)
(function_declaration name: (identifier) @local.definition.function)

(identifier) @local.reference
