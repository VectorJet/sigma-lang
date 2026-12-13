	.text
f:
	stp x29, x30, [sp, -16]!
	mov x29, sp
	adrp x0, :tlsgd:tv
	add x0, x0, :tlsgd_lo12:tv
	bl __tls_get_addr
	nop
	ldp x29, x30, [sp], 16
	ret
