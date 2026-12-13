# TLS: initial-exec (GOT) and local-exec references to an extern symbol
	.text
	.globl f
f:
	adrp x0, :gottprel:tv
	ldr x0, [x0, #:gottprel_lo12:tv]
	mrs x1, tpidr_el0
	add x0, x0, x1
	ret
g:
	mrs x0, tpidr_el0
	add x0, x0, #:tprel_hi12:tw, lsl #12
	add x0, x0, #:tprel_lo12_nc:tw
	adrp x1, :got:gv
	ldr x1, [x1, #:got_lo12:gv]
	ret
