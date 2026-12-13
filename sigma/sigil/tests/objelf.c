#include "../objelf.h"

#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct Fixture Fixture;
struct Fixture {
	const char *name;
	ObjELFTarget target;
	uint32_t reloc_type;
	uint64_t reloc_offset;
	int64_t addend;
	const unsigned char *code;
	size_t code_size;
};

static void
check(int ok, const char *what)
{
	if (!ok) {
		fprintf(stderr, "objelf test: %s (errno=%d: %s)\n",
			what, errno, strerror(errno));
		exit(1);
	}
}

static void
write_fixture(const char *dir, const Fixture *fx)
{
	char path[4096];
	unsigned char data[8] = {0x78, 0x56, 0x34, 0x12, 0, 0, 0, 0};
	ObjELF *o;
	uint32_t text, dat, bss, main_sym, data_sym, ext_sym;
	FILE *f;

	snprintf(path, sizeof path, "%s/%s.o", dir, fx->name);
	o = objelf_create(fx->target);
	check(o != NULL, "create object");

	text = objelf_add_section(o, ".text.entry", OBJELF_SHT_PROGBITS,
		OBJELF_SHF_ALLOC | OBJELF_SHF_EXECINSTR, 16, 0);
	dat = objelf_add_section(o, ".data", OBJELF_SHT_PROGBITS,
		OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE, 8, 0);
	bss = objelf_add_section(o, ".bss", OBJELF_SHT_NOBITS,
		OBJELF_SHF_ALLOC | OBJELF_SHF_WRITE, 16, 0);
	check(text != OBJELF_INVALID && dat != OBJELF_INVALID
		&& bss != OBJELF_INVALID, "add sections");
	check(objelf_append(o, text, fx->code, fx->code_size) == 0,
		"append text bytes");
	check(objelf_append(o, dat, data, sizeof data) == 0,
		"append data bytes");
	check(objelf_set_size(o, bss, 32) == 0, "size bss");

	main_sym = objelf_add_symbol(o, "main", text, 0, fx->code_size,
		OBJELF_STB_GLOBAL, OBJELF_STT_FUNC, 0);
	data_sym = objelf_add_symbol(o, "local_data", dat, 0, sizeof data,
		OBJELF_STB_LOCAL, OBJELF_STT_OBJECT, 0);
	ext_sym = objelf_add_symbol(o, "external_helper", OBJELF_SHN_UNDEF,
		0, 0, OBJELF_STB_GLOBAL, OBJELF_STT_FUNC, 0);
	check(main_sym != OBJELF_INVALID && data_sym != OBJELF_INVALID
		&& ext_sym != OBJELF_INVALID, "add symbols");
	check(objelf_add_reloc(o, text, fx->reloc_offset,
		ext_sym, fx->reloc_type, fx->addend) == 0, "add relocation");

	f = fopen(path, "wb");
	check(f != NULL, "open output");
	check(objelf_write(o, f) == 0, "write ELF object");
	check(fclose(f) == 0, "close output");
	objelf_destroy(o);
}

int
main(int argc, char **argv)
{
	static const unsigned char amd64_code[] = {0xe8, 0, 0, 0, 0};
	static const unsigned char arm64_code[] = {0x00, 0x00, 0x00, 0x94};
	static const unsigned char rv64_code[] = {0x97, 0x00, 0x00, 0x00, 0xe7, 0x80, 0x00, 0x00};
	static const unsigned char arm32_code[] = {0x00, 0x00, 0x00, 0xeb};
	Fixture fixtures[] = {
		{"amd64", {0}, 4, 1, -4, amd64_code, sizeof amd64_code},
		{"arm64", {0}, 283, 0, 0, arm64_code, sizeof arm64_code},
		{"rv64", {0}, 18, 0, 0, rv64_code, sizeof rv64_code},
		{"arm32", {0}, 28, 0, 0, arm32_code, sizeof arm32_code},
	};
	size_t i;

	if (argc != 2) {
		fprintf(stderr, "usage: %s output-directory\n", argv[0]);
		return 2;
	}
	fixtures[0].target = objelf_target_amd64();
	fixtures[1].target = objelf_target_arm64();
	fixtures[2].target = objelf_target_rv64();
	fixtures[3].target = objelf_target_arm32();
	for (i = 0; i < sizeof fixtures / sizeof fixtures[0]; i++)
		write_fixture(argv[1], &fixtures[i]);
	return 0;
}
