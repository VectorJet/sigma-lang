	.text
f:
	subq $8, %rsp
	.byte 0x66
	leaq tv@tlsgd(%rip), %rdi
	.byte 0x66, 0x66, 0x48
	call __tls_get_addr@plt
	addq $8, %rsp
	ret
