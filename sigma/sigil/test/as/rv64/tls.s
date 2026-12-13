# TLS: initial-exec (GOT) and local-exec references to an extern symbol
	.text
	.globl f
f:
	la.tls.ie a0, tv
	add a0, a0, tp
	ret
g:
	lui a0, %tprel_hi(tw)
	add a0, a0, tp, %tprel_add(tw)
	addi a0, a0, %tprel_lo(tw)
	lga a1, gv
	ret
