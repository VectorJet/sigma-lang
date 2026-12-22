@ GBA startup (ARM7TDMI, ARM state, cartridge entry at 0x08000000).
@ 0x00-0xBF is the cartridge header: the Nintendo logo, title and checksum are
@ filled in by gbafix (tools/gba/build_rom.sh); only the entry branch is ours.
	.syntax unified
	.arm
	.section .text.crt0, "ax", %progbits
	.global _start
_start:
	b	1f
	.space	0xBC
1:
	@ stacks: IRQ, then SVC, then System/User (the BIOS leaves them 3007FA0,
	@ 3007FE0 and 3007F00; set them explicitly so they are ours)
	mov	r0, #0x12
	msr	cpsr_c, r0
	ldr	sp, =__sp_irq
	mov	r0, #0x13
	msr	cpsr_c, r0
	ldr	sp, =__sp_svc
	mov	r0, #0x1f
	msr	cpsr_c, r0
	ldr	sp, =__sp_usr

	@ ROM access: prefetch buffer on, 3/1 wait states (WAITCNT)
	ldr	r1, =0x04000204
	ldr	r0, =0x4317
	strh	r0, [r1]

	@ IWRAM code: copy from ROM
	ldr	r0, =__iwtext_lma
	ldr	r1, =__iwtext_start
	ldr	r2, =__iwtext_end
7:	cmp	r1, r2
	bhs	8f
	ldr	r3, [r0], #4
	str	r3, [r1], #4
	b	7b
8:
	@ .data: copy from its load address in ROM to IWRAM
	ldr	r0, =__data_lma
	ldr	r1, =__data_start
	ldr	r2, =__data_end
2:	cmp	r1, r2
	bhs	3f
	ldr	r3, [r0], #4
	str	r3, [r1], #4
	b	2b
3:
	@ .bss: zero
	ldr	r1, =__bss_start
	ldr	r2, =__bss_end
	mov	r3, #0
4:	cmp	r1, r2
	bhs	5f
	str	r3, [r1], #4
	b	4b
5:
	@ vertical-blank interrupt: handler address for the BIOS dispatcher, the
	@ frame counter cleared, then DISPSTAT bit 3, IE bit 0 and IME on
	ldr	r0, =__irq_handler
	ldr	r1, =0x03007FFC
	str	r0, [r1]
	mov	r0, #0
	ldr	r1, =0x03007FF4
	str	r0, [r1]
	ldr	r1, =0x04000004
	mov	r0, #8
	strh	r0, [r1]
	ldr	r1, =0x04000200
	mov	r0, #1
	strh	r0, [r1]
	ldr	r1, =0x04000208
	strh	r0, [r1]

	@ main(argc = 0, argv = null): argc is an i64 pair in r0:r1, argv in r2
	mov	r0, #0
	mov	r1, #0
	mov	r2, #0
	mov	r3, #0
	ldr	lr, =__main_returned
	ldr	ip, =main
	bx	ip
	.global __main_returned
__main_returned:
	b	__main_returned
	.pool

@ IRQ handler, called by the BIOS dispatcher in IRQ mode with r0 = 0x04000000.
@ Acknowledges what fired, tells the BIOS (IntrWait flags at 0x03007FF8), counts
@ vertical blanks in the word at 0x03007FF4 and counts every source's
@ interrupts in __irq_counts[bit] (bit = its IE/IF bit number: 0 vblank,
@ 1 hblank, 2 vcount, 3..6 timers 0..3, 7 serial, 8..11 DMA 0..3, 12 keypad).
@ The BIOS has saved r0-r3, r12 and lr.
	.global __irq_handler
	.type __irq_handler, %function
__irq_handler:
	ldr	r1, [r0, #0x200]!	@ r1 = IE | IF << 16, r0 = 0x04000200
	and	r1, r1, r1, lsr #16	@ fired and enabled
	strh	r1, [r0, #2]		@ acknowledge
	ldr	r2, =0x03007FF8
	ldrh	r3, [r2]
	orr	r3, r3, r1
	strh	r3, [r2]
	tst	r1, #1
	ldrne	r2, =0x03007FF4
	ldrne	r3, [r2]
	addne	r3, r3, #1
	strne	r3, [r2]
	ldr	r2, =__irq_counts
	mov	ip, r1
1:	movs	ip, ip, lsr #1		@ the bit shifted out lands in the carry
	ldrcs	r3, [r2]
	addcs	r3, r3, #1
	strcs	r3, [r2]
	add	r2, r2, #4
	bne	1b
	@ The audio engine (gba::audio) runs from interrupts, as m4a does in
	@ pokeemerald: the vblank hook restarts the sound DMA on time whatever the
	@ game is doing (m4aSoundVSync), the vcount hook (scanline 0, once the
	@ game has had the whole blank for its VRAM work) runs the sequencer and
	@ mixes the next frame (m4aSoundMain). Weak: 0 when the program has no audio.
	push	{r1, lr}
	tst	r1, #1
	ldrne	r0, =gba.audio.__gba_audio_vblank
	blne	__irq_call
	ldr	r1, [sp]
	tst	r1, #4
	ldrne	r0, =gba.audio.__gba_audio_vcount
	blne	__irq_call
	pop	{r1, lr}
	bx	lr
	.pool

@ __irq_call(fn): call a Sigma function (AAPCS) from the IRQ handler. It runs
@ in system mode on the interrupted program's stack (the IRQ stack is small),
@ with interrupts still masked, then returns to IRQ mode. fn = 0: nothing.
	.weak	gba.audio.__gba_audio_vblank
	.weak	gba.audio.__gba_audio_vcount
	.type __irq_call, %function
__irq_call:
	cmp	r0, #0
	bxeq	lr
	mov	r2, lr			@ lr_irq
	mrs	r3, cpsr
	orr	ip, r3, #0x1F		@ system mode (I stays set)
	msr	cpsr_c, ip
	push	{r2, r3, r4, lr}	@ lr_irq, IRQ-mode cpsr, pad, lr_sys
	mov	lr, pc
	bx	r0
	pop	{r2, r3, r4, lr}
	msr	cpsr_c, r3		@ back to IRQ mode
	bx	r2

@ __gba_irq_count(bit): interrupts counted so far for IE/IF bit `bit` (0..13)
	.global __gba_irq_count
	.type __gba_irq_count, %function
__gba_irq_count:
	ldr	r1, =__irq_counts
	ldr	r0, [r1, r0, lsl #2]
	bx	lr
	.pool

@ __gba_intr_wait(mask): sleep until one of the interrupts in `mask` (IE bits)
@ fires (BIOS IntrWait, discarding flags already set)
	.global __gba_intr_wait
	.type __gba_intr_wait, %function
__gba_intr_wait:
	mov	r1, r0
	mov	r0, #1
	swi	0x040000
	bx	lr

	.section .bss
	.balign 4
__irq_counts:
	.space	14 * 4
	.text

@ __gba_vblank_wait(): sleep until the next vertical blank (BIOS call 5)
	.global __gba_vblank_wait
	.type __gba_vblank_wait, %function
__gba_vblank_wait:
	swi	0x050000
	bx	lr

@ BIOS decompression (tools/gba/gba-pack resources): src and dst are word
@ aligned, the size comes from the data's own header. The _vram forms write
@ halfwords and are the ones to use for VRAM and palette RAM; the _wram forms
@ write bytes (EWRAM / IWRAM only).
	.global __gba_lz77_vram, __gba_lz77_wram, __gba_rle_vram, __gba_rle_wram
	.type __gba_lz77_vram, %function
	.type __gba_lz77_wram, %function
	.type __gba_rle_vram, %function
	.type __gba_rle_wram, %function
__gba_lz77_wram:
	swi	0x110000
	bx	lr
__gba_lz77_vram:
	swi	0x120000
	bx	lr
__gba_rle_wram:
	swi	0x140000
	bx	lr
__gba_rle_vram:
	swi	0x150000
	bx	lr

@ __gba_huff(src, dst): BIOS Huffman (4- or 8-bit symbols); writes whole words, so
@ any word-aligned destination works, VRAM included
	.global __gba_huff
	.type __gba_huff, %function
__gba_huff:
	swi	0x130000
	bx	lr

@ __gba_assets_base(): the address of the packed resource blob that
@ gba-pack emits (0 when the ROM was built without one)
	.weak __gba_assets
	.global __gba_assets_base
	.type __gba_assets_base, %function
__gba_assets_base:
	ldr	r0, =__gba_assets
	bx	lr
	.pool
@ tells emulators and flash carts which backup device the ROM expects.
@ tools/gba/build_rom.sh sets one of the symbols from GBA_SAVE; SRAM is the
@ default so existing ROMs keep working.
	.section .rodata.sram, "a", %progbits
	.balign 4
	.ifdef GBA_SAVE_FLASH1M
	.ascii	"FLASH1M_V103\0"
	.else
	.ifdef GBA_SAVE_FLASH512
	.ascii	"FLASH512_V131\0"
	.else
	.ifdef GBA_SAVE_EEPROM
	.ascii	"EEPROM_V124\0\0"
	.else
	.ascii	"SRAM_V113\0\0\0"
	.endif
	.endif
	.endif
	.section .note.GNU-stack,"",%progbits
