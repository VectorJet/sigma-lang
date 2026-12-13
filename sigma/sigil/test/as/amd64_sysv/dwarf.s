# DWARF line table and CFI coverage beyond what the backends emit
# (differential vs GNU as).
	.file 1 "src/a.c"
	.file 2 "src/inc/b.h"
	.file 3 "c.c"
	.section .debug_info,"",@progbits
	.byte 0
	.text
f:
	.loc 1 10 3
	.cfi_startproc
	nop
	.loc 1 11 0 prologue_end
	.cfi_adjust_cfa_offset 16
	.cfi_rel_offset %rbx, 8
	nop
	.loc 2 3 7 is_stmt 0
	nop
	.loc 2 4 7 is_stmt 1 discriminator 3
	.cfi_register %r12, %rbx
	nop
	.loc 3 400 1 basic_block
	.cfi_escape 0x2e, 0x10
	nop
	.loc 3 2 1 epilogue_begin
	.cfi_undefined %r12
	.fill 70, 1, 0
	nop
	.loc 3 3 1
	.cfi_same_value %r12
	.cfi_remember_state
	.fill 300, 1, 0
	nop
	.loc 3 1 1
	.cfi_restore_state
	.fill 70000, 1, 0
	nop
	.loc 3 5 1
	.loc 3 6 1
	nop
	.cfi_endproc
	.section .text.g,"ax",@progbits
g:
	.loc 1 20 1
	.cfi_startproc
	.cfi_signal_frame
	nop
	.cfi_def_cfa rsp, 32
	nop
	.cfi_endproc
	.cfi_startproc
	.cfi_def_cfa_offset 16
	nop
	.cfi_endproc
