/*
 * sigil's ELF relocatable-object writer.
 *
 * This layer owns ELF container layout only: sections, symbols, and REL/RELA
 * records. Target instruction encoding and relocation selection are separate
 * backend responsibilities.
 */
#ifndef SIGIL_OBJELF_H
#define SIGIL_OBJELF_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

enum {
	OBJELF_CLASS32 = 1,
	OBJELF_CLASS64 = 2,

	OBJELF_DATA_LSB = 1,

	OBJELF_SHT_NULL = 0,
	OBJELF_SHT_PROGBITS = 1,
	OBJELF_SHT_SYMTAB = 2,
	OBJELF_SHT_STRTAB = 3,
	OBJELF_SHT_RELA = 4,
	OBJELF_SHT_NOTE = 7,
	OBJELF_SHT_NOBITS = 8,
	OBJELF_SHT_REL = 9,
	OBJELF_SHT_GROUP = 17,

	OBJELF_GRP_COMDAT = 1,

	OBJELF_SHF_WRITE = 1,
	OBJELF_SHF_ALLOC = 2,
	OBJELF_SHF_EXECINSTR = 4,
	OBJELF_SHF_INFO_LINK = 0x40,
	OBJELF_SHF_GROUP = 0x200,

	OBJELF_STB_LOCAL = 0,
	OBJELF_STB_GLOBAL = 1,
	OBJELF_STB_WEAK = 2,

	OBJELF_STT_NOTYPE = 0,
	OBJELF_STT_OBJECT = 1,
	OBJELF_STT_FUNC = 2,

	OBJELF_SHN_UNDEF = 0,
	OBJELF_SHN_ABS = 0xfff1,
	OBJELF_SHN_COMMON = 0xfff2,
};

#define OBJELF_INVALID UINT32_MAX

typedef struct ObjELF ObjELF;

typedef struct ObjELFTarget {
	uint8_t elf_class;
	uint8_t data;
	uint16_t machine;
	uint32_t flags;
	uint8_t rela; /* 1: SHT_RELA; 0: SHT_REL */
} ObjELFTarget;

ObjELFTarget objelf_target_amd64(void);
ObjELFTarget objelf_target_arm64(void);
ObjELFTarget objelf_target_arm32(void);
ObjELFTarget objelf_target_rv64(void);

ObjELF *objelf_create(ObjELFTarget);
/* Replace e_flags (e.g. after .attribute arch selects RVC on RISC-V). */
void objelf_set_flags(ObjELF *, uint32_t flags);
void objelf_destroy(ObjELF *);

/* Section IDs are one-based ELF section indexes; zero is reserved. */
uint32_t objelf_add_section(ObjELF *, const char *name, uint32_t type,
	uint64_t flags, uint64_t align, uint64_t entsize);
/* Section groups: add the group with objelf_add_section(".group",
 * OBJELF_SHT_GROUP, 0, 4, 4), then set its signature symbol and members.
 * Members must carry OBJELF_SHF_GROUP; their relocation sections join the
 * group automatically. objelf_write generates the section body. */
int objelf_set_group(ObjELF *, uint32_t group, uint32_t signature,
	uint32_t grpflags);
int objelf_add_group_member(ObjELF *, uint32_t group, uint32_t member);
int objelf_append(ObjELF *, uint32_t section, const void *, size_t);
int objelf_reserve_relocs(ObjELF *, size_t n);
unsigned char *objelf_section_data(ObjELF *, uint32_t section);
int objelf_append_take(ObjELF *, uint32_t section, void *, size_t n, size_t cap);
int objelf_set_size(ObjELF *, uint32_t section, uint64_t size);

/* Symbol IDs are zero-based handles local to this ObjELF instance.
 * section is an ELF section index, OBJELF_SHN_UNDEF, or OBJELF_SHN_ABS.
 */
uint32_t objelf_add_symbol(ObjELF *, const char *name, uint32_t section,
	uint64_t value, uint64_t size, uint8_t bind, uint8_t type, uint8_t other);
uint32_t objelf_find_symbol(ObjELF *, const char *name);
uint32_t objelf_define_symbol(ObjELF *, const char *name, uint32_t section,
	uint64_t value, uint64_t size, uint8_t bind, uint8_t type, uint8_t other);

/* Relocation section is the section being relocated; symbol is a symbol ID,
 * or OBJELF_INVALID for the ELF null symbol (e.g. R_RISCV_RELAX).
 * REL targets carry their addend in the relocated bytes and require addend=0.
 */
int objelf_add_reloc(ObjELF *, uint32_t section, uint64_t offset,
	uint32_t symbol, uint32_t type, int64_t addend);

/* Writes an ELF ET_REL file. Returns 0 on success, -1 and sets errno on error. */
int objelf_write(ObjELF *, FILE *);

#endif
