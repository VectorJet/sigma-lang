@ Software mixer kernel for gba::mixer (runs from IWRAM: the sections match gba.ld's
@ *(.text.iwram_*)). Samples are signed 8-bit; accumulators are signed 16-bit.
@
@ Accumulators are signed 16-bit with 5 fractional bits (1 output step = 32): a voice adds (sample*vol)>>3, so
@ eight full-scale voices still fit and the only rounding is the single one in __gba_mix_out.
@
@ A voice is a record of words (gba/mixer.sig):
@   +0  data     address of sample 0
@   +4  end      end of the playing region, in samples (the loop end, or the length)
@   +8  lstart   loop start, in samples
@   +12 flags    bit 0 active, bit 1 loops
@   +16 idx      position: whole samples
@   +20 frac     position: fraction, in the upper 16 bits
@   +24 step     samples per output sample, 16.16
@   +28 volL     0..255
@   +32 volR     0..255

	.section .text.iwram_mix, "ax", %progbits
	.arm
	.balign 4

@ __gba_mix_voice(accL, accR, n, voice): add n output samples of the voice to both accumulators
	.global __gba_mix_voice
	.type __gba_mix_voice, %function
__gba_mix_voice:
	push	{r4-r11, lr}
	ldr	r4, [r3, #12]
	tst	r4, #1
	beq	9f
	ldr	r5, [r3, #0]
	ldr	r6, [r3, #4]
	ldr	r7, [r3, #16]
	ldr	r8, [r3, #20]
	ldr	r9, [r3, #24]
	ldr	r10, [r3, #28]
	ldr	r11, [r3, #32]
1:	cmp	r7, r6
	bhs	3f
2:	ldrsb	ip, [r5, r7]
	mul	lr, ip, r10
	ldrsh	r4, [r0]
	add	r4, r4, lr, asr #3
	strh	r4, [r0], #2
	mul	lr, ip, r11
	ldrsh	r4, [r1]
	add	r4, r4, lr, asr #3
	strh	r4, [r1], #2
	adds	r8, r8, r9, lsl #16		@ fraction; the carry moves on to the whole part
	add	r7, r7, r9, lsr #16
	adc	r7, r7, #0
	subs	r2, r2, #1
	bne	1b
	b	8f
3:	ldr	ip, [r3, #12]			@ past the end: wrap if looping, else the voice is over
	tst	ip, #2
	beq	7f
	ldr	lr, [r3, #8]
	sub	r7, r7, r6
	add	r7, r7, lr
	b	1b
7:	ldr	ip, [r3, #12]
	bic	ip, ip, #1
	str	ip, [r3, #12]
8:	str	r7, [r3, #16]
	str	r8, [r3, #20]
9:	pop	{r4-r11, lr}
	bx	lr

@ __gba_mix_acc(): the two accumulators (left then right, 704 x s16 each). They live in IWRAM
@ (.bss): the inner loop reads and writes them once per sample per voice, and IWRAM does that in one
@ cycle where EWRAM's 16-bit bus takes three.
	.global __gba_mix_acc
	.type __gba_mix_acc, %function
__gba_mix_acc:
	ldr	r0, =__gba_mix_acc_buf
	bx	lr
	.pool

@ __gba_mix_out(acc, out, n, gain): out[i] = clamp(round(acc[i] * gain / 8192), -128, 127) as a byte; acc[i] = 0
	.global __gba_mix_out
	.type __gba_mix_out, %function
__gba_mix_out:
	push	{r4, lr}
	mov	r4, #0
1:	ldrsh	ip, [r0]
	strh	r4, [r0], #2
	mul	lr, ip, r3
	add	lr, lr, #4096			@ round to nearest
	mov	lr, lr, asr #13			@ 8 (gain 256 = unity) + 5 fractional bits
	cmp	lr, #127
	movgt	lr, #127
	cmn	lr, #128
	mvnlt	lr, #127			@ -128
	strb	lr, [r1], #1
	subs	r2, r2, #1
	bne	1b
	pop	{r4, lr}
	bx	lr
	.pool

	.section .bss
	.balign 4
__gba_mix_acc_buf:
	.space	2816
