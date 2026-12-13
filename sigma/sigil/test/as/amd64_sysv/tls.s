# TLS: initial-exec (GOT) and local-exec, GOT data and PLT calls
	.text
f:
	movq %fs:0, %rax
	addq tv@gottpoff(%rip), %rax
	movq %fs:0, %rcx
	leaq tw@tpoff(%rcx), %rcx
	movq gv@gotpcrel(%rip), %rdx
	callq h@plt
	ret
