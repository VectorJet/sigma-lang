	.syntax unified
	.arm
	.text
f:
	ldrsb r0, [r1]
	mov pc, lr
