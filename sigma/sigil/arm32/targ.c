#include "all.h"

int arm32_rsave[] = {
	R0, R1, R2, R3, IP,
	-1
};
int arm32_rclob[] = {
	R4, R5, R6, R7, R8, R9, R10,
	-1
};

#define RGLOB (BIT(FP) | BIT(SP) | BIT(LR))

static int
arm32_memargs(int op)
{
	(void)op;
	return 0;
}

/* no floating point registers: fpr0 points past the integer ones */
Target T_arm32 = {
	.name = "arm32",
	.ptrsz = 4,
	.at = '%',
	.gpr0 = R0,
	.ngpr = NGPR,
	.fpr0 = LR + 1,
	.nfpr = 0,
	.rglob = RGLOB,
	.nrglob = 3,
	.rsave = arm32_rsave,
	.nrsave = {NGPS, 0},
	.retregs = arm32_retregs,
	.argregs = arm32_argregs,
	.memargs = arm32_memargs,
	.abi0 = elimsb,
	.abi1 = arm32_abi,
	.isel = arm32_isel,
	.emitfn = arm32_emitfn,
	.emitdwarf = arm32_emitdwarf,
	.emitstart = arm32_emitstart,
	.emitfin = elf_emitfin,
	.asloc = ".L",
	.cansel = 0,
};

MAKESURE(globals_are_not_arguments,
	(RGLOB & (BIT(R10+1) - 1)) == 0
);
MAKESURE(arrays_size_ok,
	sizeof arm32_rsave == (NGPS+1) * sizeof(int) &&
	sizeof arm32_rclob == (NCLR+1) * sizeof(int)
);
