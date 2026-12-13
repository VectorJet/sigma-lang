/* GBA cartridge: code and constants in ROM, .data/.bss in IWRAM (fast, 32 KiB).
 * EWRAM (256 KiB) is left to the program and the allocator. */
OUTPUT_FORMAT("elf32-littlearm")
ENTRY(_start)
MEMORY
{
	rom   (rx)  : ORIGIN = 0x08000000, LENGTH = 32M
	iwram (rwx) : ORIGIN = 0x03000000, LENGTH = 32K
	ewram (rwx) : ORIGIN = 0x02000000, LENGTH = 256K
}
SECTIONS
{
	/* ROM image: crt0 (the cartridge entry must come first), then the IWRAM
	 * code's load image, then the rest of the code and constants, then the
	 * load image of .data. */
	.crt0 : {
		*(.text.crt0)
		. = ALIGN(4);
	} > rom
	__iwtext_lma = ADDR(.crt0) + SIZEOF(.crt0);
	/* The hot gba code runs from IWRAM: one cycle per instruction instead
	 * of the cartridge bus's several. Needs sigil -F (one section per
	 * function). `iwram_`-prefixed functions of a program go there too. */
	.iwtext : AT(__iwtext_lma) {
		__iwtext_start = .;
		/* the per-frame modules; tile, arts, fixed, sound, timer and the sprite
		 * setup/affine functions stay in ROM (IWRAM is only 32 KiB) */
		*(.text.gba.regs.*)
		*(.text.gba.video.*)
		*(.text.gba.dma.*)
		*(.text.gba.text.*)
		*(.text.gba.input.*)
		*(.text.gba.irq.*)
		*(.text.gba.save.*)   /* SRAM shares the cartridge bus: must run from IWRAM */
		*(.text.gba.sprite.place)
		*(.text.gba.sprite.move_to)
		*(.text.gba.sprite.hide)
		*(.text.gba.sprite.hide_all)
		*(.text.gba.sprite.set_tile)
		*(.text.gba.sprite.mirror)
		*(.text.gba.sprite.obj_color)
		*(.text.gba.map.draw_block)   /* map streaming: see gba/map.sig */
		*(.text.gba.map.screen_offset)
		*(.text.iwram_*)
		. = ALIGN(4);
		__iwtext_end = .;
	} > iwram
	.text __iwtext_lma + SIZEOF(.iwtext) : {
		*(.text .text.*)
		/* Relocation-resolved, read-only data (e.g. sigil's symbol table)
		 * is immutable after link and belongs in cartridge ROM, not IWRAM. */
		*(.data.rel.ro .data.rel.ro.*)
		*(.rodata .rodata.*)
		/* ARM EHABI unwind tables. libgcc objects (e.g. _divdi3.o) carry
		 * .ARM.exidx; if left orphaned, GNU ld places it right after .text,
		 * on top of the .data load address. Keep both tables in the ROM
		 * image and include them in SIZEOF(.text) before __data_lma. */
		. = ALIGN(8);
		KEEP(*(.ARM.extab* .gnu.linkonce.armextab.*))
		KEEP(*(.ARM.exidx* .gnu.linkonce.armexidx.*))
		. = ALIGN(4);
	} > rom
	__data_lma = ADDR(.text) + SIZEOF(.text);
	.data : AT(__data_lma) {
		__data_start = .;
		*(.data .data.*)
		. = ALIGN(4);
		__data_end = .;
	} > iwram
	.bss (NOLOAD) : {
		__bss_start = .;
		*(.bss .bss.* COMMON)
		. = ALIGN(4);
		__bss_end = .;
	} > iwram
	/* BIOS default stacks (user stack grows down from below the SVC stack) */
	__sp_irq = 0x03007FA0;
	__sp_svc = 0x03007FE0;
	__sp_usr = 0x03007F00;
	__ewram_start = ORIGIN(ewram);
	__ewram_end = ORIGIN(ewram) + LENGTH(ewram);
	/DISCARD/ : { *(.note*) *(.comment) *(.ARM.attributes) }
}
