((line_comment) @injection.content (#set! injection.language "comment"))
((block_comment) @injection.content (#set! injection.language "comment"))

; @asm bodies are GNU as; internc bodies are C.
((raw_block "asm" (c_block) @injection.content)
  (#set! injection.language "asm")
  (#set! injection.include-children))
((internc_block (c_block) @injection.content)
  (#set! injection.language "c")
  (#set! injection.include-children))
