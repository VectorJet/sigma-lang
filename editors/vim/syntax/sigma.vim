" Vim syntax file for Sigma (.sig, .sigs, .sigma).
" Follows editors/vscode/syntaxes/sigma.tmLanguage.json.
" Install by copying editors/vim/* into ~/.vim (or use a plugin manager).

if exists('b:current_syntax')
  finish
endif

syn case match

" Comments ------------------------------------------------------------------
syn keyword sigmaTodo contained TODO FIXME XXX NOTE
syn match   sigmaLineComment '//.*$' contains=sigmaTodo,@Spell
syn region  sigmaBlockComment start='/\*' end='\*/' contains=sigmaBlockComment,sigmaTodo

" Identifiers and words -----------------------------------------------------
syn match sigmaIdentifier '\<[a-z_][A-Za-z0-9_]*\>'

syn match sigmaKeyword '\<\%(if\|elif\|else\|match\|limit\|return\|break\|continue\|guard\|halt\|resume\|over\)\>'
syn match sigmaKeyword '\<\%(use\|until\|in\|to\|where\)\>'
syn match sigmaStorage '\<\%(func\|op\|store\|union\|errset\|type\|effect\|closure\|complex\|matrix\|tensor\|foreign\|expr\|mut\|set\|const\)\>'
syn match sigmaModifier '\<\%(export\|public\|private\|pure\|readonly\|isolated\|noescape\|inout\|own\|unsafe\|comptime\|mode\)\>'
syn match sigmaOperatorWord '\<\%(addr\|deref\|and\|or\|nor\|xor\|not\|as\)\>'
syn match sigmaSoftKeyword '\<\%(caps\|constraint\|defaults\|defer\|derive\|env\|errdefer\|eval\|from\|interface\|internc\|inv\|invariant\|link\|on\|onerror\|packed\|post\|pre\|pred\|predicate\|reverse\|section\|should_fail\|skip\|step\|swap\|syntax\|take\|targets\|test\|timeline\|timeout\|wrt\|zork\)\>'

" Literals ------------------------------------------------------------------
syn keyword sigmaBoolean true false
syn keyword sigmaNull null infty

syn match sigmaNumber '\<0[xX][0-9A-Fa-f][0-9A-Fa-f_]*\>'
syn match sigmaNumber '\<0[oO][0-7][0-7_]*\>'
syn match sigmaNumber '\<0[bB][01][01_]*\>'
syn match sigmaFloat  '\<[0-9][0-9_]*\.[0-9][0-9_]*\%([eE][+-]\=[0-9][0-9_]*\)\=\>'
syn match sigmaFloat  '\<[0-9][0-9_]*[eE][+-]\=[0-9][0-9_]*\>'
syn match sigmaNumber '\<[0-9][0-9_]*\>'

syn match sigmaChar "'\\.'"
syn match sigmaChar "'[^'\\]'"
syn match sigmaByte "b'\\.'"
syn match sigmaByte "b'[^'\\]'"

" Strings -------------------------------------------------------------------
syn match   sigmaEscape '\\x[0-9A-Fa-f]\{2\}' contained
syn match   sigmaEscape '\\[ntr0\\"'']' contained
syn match   sigmaBadEscape '\\[^ntr0\\"x]' contained

syn region sigmaString start=+"+ skip=+\\\\\|\\"+ end=+"+ contains=sigmaEscape,sigmaBadEscape,@Spell
syn region sigmaCString start=+c"+ skip=+\\\\\|\\"+ end=+"+ contains=sigmaEscape,sigmaBadEscape,@Spell
syn region sigmaRawString start=+r"+ skip=+""+ end=+"+ contains=@Spell

syn match   sigmaInterpBegin '{{' contained
syn match   sigmaInterpEnd '}}' contained
syn region  sigmaInterp start='{' end='}' contained contains=@sigmaCode
syn region  sigmaFString start=+f"+ skip=+\\\\\|\\"+ end=+"+ contains=sigmaEscape,sigmaBadEscape,sigmaInterpBegin,sigmaInterpEnd,sigmaInterp,@Spell

syn region sigmaTripleString start=+"""+ end=+"""+ contains=sigmaEscape,sigmaBadEscape,@Spell
syn region sigmaCTripleString start=+c"""+ end=+"""+ contains=sigmaEscape,sigmaBadEscape,@Spell
syn region sigmaRawTripleString start=+r"""+ end=+"""+ contains=@Spell
syn region sigmaFTripleString start=+f"""+ end=+"""+ contains=sigmaEscape,sigmaBadEscape,sigmaInterpBegin,sigmaInterpEnd,sigmaInterp,@Spell

" Attributes and raw bodies ------------------------------------------------
syn match sigmaAttribute '@[A-Za-z_][A-Za-z0-9_]*'
syn region sigmaRawBlock start='\<\%(@asm\|@sigil\|internc\)\>.*{' end='}' contains=sigmaRawBlock,sigmaLineComment,sigmaBlockComment,sigmaString,sigmaChar

syn cluster sigmaCode contains=sigmaLineComment,sigmaBlockComment,sigmaKeyword,sigmaStorage,sigmaModifier,sigmaOperatorWord,sigmaSoftKeyword,sigmaBoolean,sigmaNull,sigmaNumber,sigmaFloat,sigmaChar,sigmaByte,sigmaString,sigmaCString,sigmaRawString,sigmaFString,sigmaTripleString,sigmaCTripleString,sigmaRawTripleString,sigmaFTripleString,sigmaAttribute,sigmaFunction,sigmaFuncDef,sigmaTypeName,sigmaConstant,sigmaType,sigmaOperator

" Names and definitions ----------------------------------------------------
syn match sigmaFuncDef '\<\%(func\|op\)\s\+\zs[a-z_][A-Za-z0-9_]*'
syn match sigmaTypeDef '\<\%(store\|union\|errset\|type\|interface\|constraint\)\s\+\zs[A-Za-z_][A-Za-z0-9_]*'
syn match sigmaFunction '\<[a-z_][A-Za-z0-9_]*\ze\s*\['
syn match sigmaTypeName '\<[A-Z][A-Za-z0-9_]*\>'
syn match sigmaConstant '\<[A-Z][A-Z0-9_]\{1,}\>'

syn keyword sigmaType int u1 float byte bit bool char str cstr ptr rawptr voidptr
syn keyword sigmaType slice rawslice array tuple void any num word logical container
syn keyword sigmaType callable aggregate structype optype variable sym usize isize
syn keyword sigmaType i8 i16 i32 i64 i128 u8 u16 u32 u64 u128 f32 f64

" Operators and punctuation ------------------------------------------------
syn match sigmaOperator '<<|\|>>|\|++\|+%\|-%\|\*%\|+|\|-|\|\*|\|\*\*\|<<\|>>\|==\|!=\|<=\|>=\|&&\|||\|=>\|->\|::\|\.\.\|\^\^\|[-+*/%&|^~!?=<>]'
syn match sigmaDelimiter '[\[\]{}()]'
syn match sigmaSeparator '[,;:.]'

" Highlight links ----------------------------------------------------------
hi def link sigmaTodo          Todo
hi def link sigmaLineComment   Comment
hi def link sigmaBlockComment  Comment
hi def link sigmaIdentifier    Identifier
hi def link sigmaKeyword       Keyword
hi def link sigmaStorage       StorageClass
hi def link sigmaModifier      StorageClass
hi def link sigmaOperatorWord  Keyword
hi def link sigmaSoftKeyword   Keyword
hi def link sigmaBoolean       Boolean
hi def link sigmaNull          Constant
hi def link sigmaNumber        Number
hi def link sigmaFloat         Float
hi def link sigmaChar          Character
hi def link sigmaByte          Character
hi def link sigmaEscape        SpecialChar
hi def link sigmaBadEscape     Error
hi def link sigmaString        String
hi def link sigmaCString       String
hi def link sigmaRawString     String
hi def link sigmaTripleString  String
hi def link sigmaCTripleString String
hi def link sigmaRawTripleString String
hi def link sigmaFString       String
hi def link sigmaFTripleString String
hi def link sigmaInterpBegin   SpecialChar
hi def link sigmaInterpEnd     SpecialChar
hi def link sigmaInterp        Special
hi def link sigmaAttribute     PreProc
hi def link sigmaRawBlock      Special
hi def link sigmaFuncDef       Function
hi def link sigmaTypeDef       Type
hi def link sigmaFunction      Function
hi def link sigmaTypeName      Type
hi def link sigmaConstant      Constant
hi def link sigmaType          Type
hi def link sigmaOperator      Operator
hi def link sigmaDelimiter     Delimiter
hi def link sigmaSeparator     Delimiter

let b:current_syntax = 'sigma'
