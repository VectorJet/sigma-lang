/**
 * Tree-sitter grammar for Sigma (.sig, .sigs), for editor highlighting,
 * bracket matching, indentation and the outline.
 *
 * Written from the compiler's lexer and parser
 * (sigma/compiler/infrastructure/lexer/, sigma/compiler/features/) and the
 * Sigma book. It is deliberately permissive: the bodies of @asm, @sigil and
 * internc are balanced token trees, and a few constructs accept more than
 * `sigc` does, so an editor keeps working while a file is being typed.
 *
 * Generate the parser (src/parser.c, which Zed and Helix compile) with
 *   cd editors/tree-sitter-sigma && tree-sitter generate && tree-sitter test
 */

const PREC = {
  assign: 1,
  range: 2,
  or: 3,
  and: 4,
  bitor: 5,
  bitxor: 6,
  bitand: 7,
  equality: 8,
  compare: 9,
  shift: 10,
  add: 11,
  multiply: 12,
  unary: 13,
  cast: 14,
  postfix: 15,
  call: 16,
  field: 17,
};

const MODIFIERS = [
  'export', 'public', 'private', 'internal', 'pure', 'readonly',
  'isolated', 'noescape', 'inout', 'own', 'unsafe', 'comptime',
];

const PRIMITIVE_TYPES = [
  'int', 'u1', 'float', 'byte', 'bit', 'bool', 'char', 'str', 'cstr',
  'ptr', 'rawptr', 'voidptr', 'slice', 'rawslice', 'array', 'tuple',
  'void', 'any', 'num', 'word', 'logical', 'container', 'callable',
  'aggregate', 'structype', 'optype', 'variable', 'sym', 'usize', 'isize',
  'i8', 'i16', 'i32', 'i64', 'i128', 'u8', 'u16', 'u32', 'u64', 'u128',
  'f32', 'f64',
];

const UNARY_OPS = ['!', '~', '-', '+', '&', 'not', 'addr', 'deref', 'own', 'noescape', 'isolated'];

const BINARY_OPS = [
  ['or', PREC.or], ['and', PREC.and], ['nor', PREC.or], ['xor', PREC.bitxor],
  ['||', PREC.or], ['&&', PREC.and],
  ['|', PREC.bitor], ['^^', PREC.bitxor], ['&', PREC.bitand],
  ['==', PREC.equality], ['!=', PREC.equality],
  ['<', PREC.compare], ['<=', PREC.compare], ['>', PREC.compare], ['>=', PREC.compare],
  ['<<', PREC.shift], ['>>', PREC.shift], ['<<|', PREC.shift], ['>>|', PREC.shift],
  ['..', PREC.range], ['until', PREC.range],
  ['+', PREC.add], ['-', PREC.add], ['++', PREC.add], ['+%', PREC.add], ['-%', PREC.add],
  ['+|', PREC.add], ['-|', PREC.add],
  ['*', PREC.multiply], ['/', PREC.multiply], ['%', PREC.multiply], ['^', PREC.multiply],
  ['**', PREC.multiply], ['*|', PREC.multiply], ['*%', PREC.multiply],
];

const ASSIGN_OPS = ['=', '+=', '-=', '*=', '/=', '%=', '&=', '|=', '^=', '<<=', '>>=', '++=', '+%=', '-%=', '*%=', '+|=', '-|=', '*|='];

function commaSep(rule) {
  return optional(commaSep1(rule));
}

function commaSep1(rule) {
  return seq(rule, repeat(seq(',', rule)), optional(','));
}

module.exports = grammar({
  name: 'sigma',

  word: $ => $.identifier,

  extras: $ => [/\s/, $.line_comment, $.block_comment],

  conflicts: $ => [
    [$._item, $._expression],
    // a bracket after a name is either a call, an index, or a type argument
    // `expr x = if ... { }` and an if expression as a statement
    [$._expression, $._statement],
    // a field declaration and an expression statement in a store body
    [$.function_declaration, $._expression],
    [$.modifiers, $.attribute_statement],
    [$.attribute_statement],
    [$.type, $.sized_type],
    [$.match_arm, $._expression],
    [$.parameter_list, $.closure_expression],
    [$.closure_type, $.closure_expression],
    [$.parameter, $._expression],
  ],

  rules: {
    source_file: $ => seq(optional($.shebang), repeat($._item)),

    shebang: $ => token(prec(1, /#![^\n]*/)),

    _item: $ => choice(
      $.use_declaration,
      $.mode_declaration,
      $.syntax_declaration,
      $.const_declaration,
      $.binding_declaration,
      $.store_declaration,
      $.type_declaration,
      $.foreign_declaration,
      $.function_declaration,
      $.raw_block,
      $.internc_block,
      $.hash_attribute,
      $.decl_statement,
      $.attribute_statement,
      // .sigs scripts run statements at the top level
      $.set_statement,
      $.defer_statement,
      $.return_statement,
      $.expression_statement,
    ),

    // ---- declarations ---------------------------------------------------

    use_declaration: $ => prec.right(seq(
      optional($.modifiers),
      'use',
      choice(
        seq(
          optional('header'),
          $.string,
          optional(seq('as', field('alias', $.identifier))),
          optional($.use_group),
        ),
        seq('[', commaSep1(choice($.use_spec, $.use_source)), ']'),
      ),
      optional(';'),
    )),

    use_group: $ => seq('{', commaSep($.identifier), '}'),

    use_source: $ => seq('from', field('source', choice($.path, $.identifier))),

    use_spec: $ => prec.right(seq(
      field('path', choice($.path, $.identifier)),
      optional(seq('from', field('source', choice($.path, $.identifier)))),
      optional(seq('as', field('alias', $.identifier))),
    )),

    path: $ => prec.right(seq(
      field('head', $.identifier),
      repeat1(seq('::', choice(field('part', $.identifier), '*'))),
    )),

    syntax_declaration: $ => prec.right(seq(
      'syntax',
      repeat(choice($.identifier, $.string, $.primitive_type, '=>', ',', '*', ':', 'type')),
      optional(';'),
    )),

    mode_declaration: $ => prec.right(seq('mode', '[', field('name', $.identifier), ']', optional(';'))),

    const_declaration: $ => prec.right(seq(
      optional($.modifiers),
      'const',
      field('name', $.identifier),
      optional(seq(':', field('type', $.type))),
      optional(seq('=', field('value', $._expression))),
      optional(';'),
    )),

    binding_declaration: $ => prec.right(seq(
      choice('expr', 'mut'),
      field('name', $.identifier),
      optional(seq(':', field('type', $.type))),
      optional(seq('=', field('value', $._expression))),
      optional(';'),
    )),

    store_declaration: $ => seq(
      optional($.modifiers),
      choice('store', 'union', 'errset', 'interface', 'constraint'),
      optional(seq('[', field('kind', choice($.path, $.identifier)), ']')),
      field('name', $.identifier),
      optional($.generic_parameters),
      field('body', $.declaration_block),
    ),

    declaration_block: $ => seq(
      '{',
      repeat(choice(
        $.field_declaration,
        $.const_declaration,
        $.binding_declaration,
        $.function_declaration,
        $.use_declaration,
        $.hash_attribute,
        $.attribute_statement,
        $.block,
      )),
      '}',
    ),

    field_declaration: $ => seq(
      optional($.modifiers),
      field('name', $.identifier),
      optional(field('payload', $.parameter_list)),
      optional(seq(':', field('type', $.type))),
      optional(seq('=', field('value', $._expression))),
      optional(choice(';', ',')),
    ),


    type_declaration: $ => seq(
      'type',
      field('name', $.identifier),
      optional($.generic_parameters),
      '=',
      field('value', $.type),
      optional(';'),
    ),

    foreign_declaration: $ => seq('foreign', optional($.string), $.declaration_block),

    function_declaration: $ => prec.right(seq(
      optional($.modifiers),
      choice('func', 'op', 'predicate', 'pred'),
      field('name', $.identifier),
      repeat($.parameter_list),
      optional($.return_type),
      optional($.hook),
      optional(seq('=', choice($.raw_block, $._expression))),
      optional(field('body', $.block)),
      optional(';'),
    )),

    hook: $ => seq('->', field('when', $.identifier), $.arguments),

    _modifier: $ => choice(...MODIFIERS),

    modifiers: $ => prec.right(repeat1(choice($._modifier, $.attribute))),

    generic_parameters: $ => seq('[', commaSep1($.type_parameter), ']'),

    type_parameter: $ => seq(
      field('name', $.identifier),
      optional(seq(':', field('constraint', $.type))),
    ),

    parameter_list: $ => seq('[', commaSep(choice($.parameter, $.variadic)), optional(','), ']'),

    variadic: $ => '...',

    parameter: $ => seq(
      optional($.modifiers),
      field('name', $.identifier),
      optional(seq(':', field('type', $.type))),
      optional(seq('=', field('default', $._expression))),
    ),

    return_type: $ => seq('return', '[', field('type', $.type), ']'),

    // ---- types ----------------------------------------------------------

    type: $ => choice(
      $._type_atom,
      $.union_type,
      $.intersection_type,
      $.error_type,
      $.pointer_type,
      $.sized_type,
      $.function_type,
      $.closure_type,
      $.parenthesized_type,
      $.optional_type,
      $.tuple_type,
    ),

    optional_type: $ => prec.right(seq('?', $.type)),

    tuple_type: $ => seq('(', $.type, ',', commaSep($.type), ')'),

    _type_atom: $ => choice(
      $.primitive_type,
      $.null,
      $.path,
      $.identifier,
    ),

    primitive_type: $ => choice(...PRIMITIVE_TYPES),

    union_type: $ => prec.left(1, seq($.type, '|', $.type)),

    intersection_type: $ => prec.left(1, seq($.type, '+', $.type)),

    error_type: $ => prec.left(1, seq($.type, '!', $.type)),

    pointer_type: $ => prec.right(seq(choice('*', 'own', 'noescape', 'isolated', 'mut', 'inout'), $.type)),

    sized_type: $ => prec.left(seq($._type_atom, repeat1($.type_arguments))),

    type_arguments: $ => seq(
      '[',
      commaSep1(choice($._expression, $.primitive_type, $.function_type, $.closure_type, '...', '..')),
      optional(','),
      ']',
    ),

    function_type: $ => prec.right(seq(
      'func',
      optional($.parameter_list),
      optional($.return_type),
    )),

    closure_type: $ => prec.right(seq(
      'closure',
      optional($.parameter_list),
      optional($.return_type),
    )),

    parenthesized_type: $ => seq('(', $.type, ')'),

    // ---- statements and expressions ------------------------------------

    block: $ => seq('{', repeat($._statement), '}'),

    _statement: $ => choice(
      $.binding_declaration,
      $.const_declaration,
      $.set_statement,
      $.return_statement,
      $.break_statement,
      $.continue_statement,
      $.halt_statement,
      $.defer_statement,
      $.hash_attribute,
      $.decl_statement,
      $.attribute_statement,
      $.expression_statement,
    ),

    set_statement: $ => seq(
      'set',
      field('place', $._expression),
      field('operator', choice(...ASSIGN_OPS)),
      field('value', $._expression),
      optional(';'),
    ),

    return_statement: $ => prec.right(seq('return', optional($._expression), optional(';'))),
    break_statement: $ => seq('break', optional(';')),
    continue_statement: $ => seq('continue', optional(';')),
    halt_statement: $ => seq('halt', optional(';')),
    defer_statement: $ => seq(choice('defer', 'errdefer'), $._expression, optional(';')),

    expression_statement: $ => seq($._expression, optional(';')),

    _expression: $ => choice(
      $.identifier,
      $.number,
      $.float,
      $.string,
      $.raw_string,
      $.c_string,
      $.f_string,
      $.char,
      $.byte,
      $.boolean,
      $.null,
      $.path,
      $.apply_expression,
      $.field_expression,
      $.try_expression,
      $.cast_expression,
      $.unary_expression,
      $.binary_expression,
      $.assignment_expression,
      $.parenthesized_expression,
      $.tuple_expression,
      $.array_expression,
      $.block,
      $.if_expression,
      $.match_expression,
      $.limit_expression,
      $.over_expression,
      $.sizeof_expression,
      $.closure_expression,
      $.raw_block,
      $.hash_attribute,
      $.decl_statement,
      $.attribute_statement,
    ),

    apply_expression: $ => prec(PREC.call, seq(
      field('target', $._expression),
      field('arguments', $.arguments),
    )),

    arguments: $ => seq(
      '[',
      commaSep(choice($._expression, $.function_type, $.closure_type, $.slice_range)),
      optional(','),
      ']',
    ),

    slice_range: $ => prec.right(choice(
      '..', ':',
      seq(choice('..', ':'), $._expression),
      seq($._expression, choice('..', ':')),
      seq($._expression, ':', $._expression),
    )),

    field_expression: $ => prec(PREC.field, seq(
      field('value', $._expression),
      '.',
      field('field', $.identifier),
    )),

    try_expression: $ => prec(PREC.postfix, seq($._expression, '?')),

    cast_expression: $ => prec.left(PREC.cast, seq(
      field('value', $._expression),
      'as',
      field('type', choice($.type, $.arguments)),
    )),

    unary_expression: $ => prec(PREC.unary, seq(
      field('operator', choice(...UNARY_OPS)),
      field('operand', $._expression),
    )),

    binary_expression: $ => choice(...BINARY_OPS.map(([op, p]) => prec.left(p, seq(
      field('left', $._expression),
      field('operator', op),
      field('right', $._expression),
    )))),

    assignment_expression: $ => prec.left(PREC.assign, seq(
      field('left', $._expression),
      field('operator', choice(...ASSIGN_OPS)),
      field('right', $._expression),
    )),

    parenthesized_expression: $ => seq('(', $._expression, ')'),

    tuple_expression: $ => seq('(', $._expression, ',', commaSep($._expression), ')'),

    array_expression: $ => seq('[', commaSep($._expression), optional(','), ']'),

    condition: $ => seq('[', optional($._expression), ']'),

    if_expression: $ => seq(
      'if',
      field('condition', $.condition),
      field('consequence', $.block),
      repeat(seq('elif', field('condition', $.condition), field('consequence', $.block))),
      optional(seq('else', field('alternative', choice($.block, $.if_expression)))),
    ),

    limit_expression: $ => seq(
      'limit',
      repeat($.condition),
      field('body', $.block),
    ),

    over_expression: $ => seq(
      'over',
      '[',
      commaSep1($.over_clause),
      ']',
      field('body', $.block),
    ),

    over_clause: $ => seq(
      field('name', $.identifier),
      '=',
      field('start', $._expression),
      choice('until', 'to'),
      field('end', $._expression),
      optional(seq('step', field('step', $._expression))),
      optional('reverse'),
    ),

    sizeof_expression: $ => seq('sizeof', choice(seq('(', $._expression, ')'), seq('[', $.type, ']'))),

    match_expression: $ => seq(
      'match',
      field('value', $._expression),
      '{',
      repeat($.match_arm),
      '}',
    ),

    match_arm: $ => seq(
      field('pattern', $.pattern),
      '=>',
      field('value', choice($.block, $._expression, $.return_statement, $.break_statement, $.continue_statement)),
      optional(','),
    ),

    pattern: $ => choice(
      $.wildcard_pattern,
      seq($.primitive_type, optional($.arguments)),
      $._expression,
    ),

    wildcard_pattern: $ => '_',

    closure_expression: $ => seq(
      'closure',
      optional(seq('[', commaSep($._expression), ']')),
      repeat($.parameter_list),
      optional($.return_type),
      field('body', $.block),
    ),

    // ---- attributes and raw bodies -------------------------------------

    attribute: $ => seq('@', alias($.identifier, $.attribute_name)),

    attribute_statement: $ => seq(
      $.attribute,
      repeat(choice($.identifier, $.string, $.block, $.arguments)),
      optional(';'),
    ),

    decl_statement: $ => prec.right(seq(
      '@decl',
      repeat(choice($.identifier, $.string)),
      optional($.c_block),
      optional(';'),
    )),

    hash_attribute: $ => seq('#', '[', repeat($._hash_token), ']'),

    _hash_token: $ => choice($.identifier, $.string, $.number, ',', '=', seq('(', repeat($._hash_token), ')')),

    raw_block: $ => seq(
      '@',
      choice('asm', 'sigil'),
      optional(alias($.identifier, $.architecture)),
      $.c_block,
    ),

    internc_block: $ => seq('internc', $.c_block),

    c_block: $ => seq('{', repeat(choice($.c_text, $.c_block)), '}'),

    c_text: $ => /[^{}]+/,

    // ---- literals -------------------------------------------------------

    identifier: $ => /[A-Za-z_][A-Za-z0-9_]*/,

    number: $ => choice(
      /0[xX][0-9A-Fa-f][0-9A-Fa-f_]*/,
      /0[oO][0-7][0-7_]*/,
      /0[bB][01][01_]*/,
      /[0-9][0-9_]*/,
    ),

    float: $ => choice(
      /[0-9][0-9_]*\.[0-9][0-9_]*([eE][+-]?[0-9][0-9_]*)?/,
      /[0-9][0-9_]*[eE][+-]?[0-9][0-9_]*/,
    ),

    string: $ => choice(
      seq('"', repeat(choice($.escape_sequence, token.immediate(prec(1, /[^"\\]+/)))), token.immediate('"')),
      seq('"""', repeat(choice($.escape_sequence, token.immediate(prec(1, /[^"\\]+|"/)))), token.immediate('"""')),
    ),

    raw_string: $ => choice(
      seq('r"', repeat(token.immediate(prec(1, /[^"]+|""/))), token.immediate('"')),
      seq('r"""', repeat(token.immediate(prec(1, /[^"]+|"/))), token.immediate('"""')),
    ),

    c_string: $ => choice(
      seq('c"', repeat(choice($.escape_sequence, token.immediate(prec(1, /[^"\\]+/)))), token.immediate('"')),
      seq('c"""', repeat(choice($.escape_sequence, token.immediate(prec(1, /[^"\\]+|"/)))), token.immediate('"""')),
    ),

    f_string: $ => choice(
      seq('f"', repeat(choice($.escape_sequence, $.interpolation, token.immediate(prec(1, /\{\{|\}\}|[^"\\{}]+/)))), token.immediate('"')),
      seq('f"""', repeat(choice($.escape_sequence, $.interpolation, token.immediate(prec(1, /\{\{|\}\}|[^"\\{}]+|"/)))), token.immediate('"""')),
    ),

    interpolation: $ => seq('{', optional($._expression), '}'),

    escape_sequence: $ => token.immediate(/\\x[0-9A-Fa-f]{2}|\\[ntr0\\"']/),

    char: $ => seq("'", choice($.escape_sequence, /[^'\\]/), "'"),

    byte: $ => token(seq('b', "'", choice(/\\x[0-9A-Fa-f]{2}|\\[ntr0\\"']/, /[^'\\]/), "'")),

    boolean: $ => choice('true', 'false'),

    null: $ => 'null',

    // ---- lexer ----------------------------------------------------------

    line_comment: $ => token(seq('//', /.*/)),

    block_comment: $ => token(seq('/*', /[^*]*\*+([^/*][^*]*\*+)*/, '/')),
  },
});
