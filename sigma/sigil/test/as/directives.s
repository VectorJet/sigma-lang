
	.section .data.foo,"awG",%progbits,foo,comdat
	.globl foo
	.type foo, %object
	.size foo, 4
foo:
	.4byte 1
	.section .rodata.foo,"aG",%progbits,foo,comdat
	.4byte foo

	.section .rodata.lone,"aG",%progbits,sig_undef,comdat
	.byte 1

	.section .rodata.plain,"aG",%progbits,grp2
	.byte 2

	.section .rodata.foo,"a",%progbits
	.byte 3

	.section .rodata.str1.1,"aMS",%progbits,1
	.asciz "merge"

	.pushsection .data
	.byte 7
	.pushsection .rodata.plain,"aG",%progbits,grp2
	.byte 4
	.popsection
	.byte 8
	.popsection
	.byte 5
	.data
	.previous
	.byte 6

	.section .note.sigil,"a",%note
	.balign 4
	.4byte 6, 4, 1
	.asciz "sigil"
	.balign 4
	.4byte 0x12345678

	.section .init_array,"aw",%init_array
	.balign 4
	.4byte 0

	.bss
	.byte 0
	.lcomm lbuf, 24
	.lcomm lbyte, 1
	.lcomm lhalf, 2
	.lcomm lword, 3
	.lcomm lquad, 16
	.data
	.4byte lbuf

	.section .note.untyped,"a"
	.byte 1
	.section .note.GNU-stack,""
	.section .fini_array
	.balign 4
	.4byte 0
