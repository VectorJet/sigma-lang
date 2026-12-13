	.text
f:
	addi sp, sp, -16
	sd ra, 8(sp)
	la.tls.gd a0, tv
	call __tls_get_addr
	ld ra, 8(sp)
	addi sp, sp, 16
	ret
