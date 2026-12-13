#include "../all.h"

/* 32-bit ARM (ARMv4T, ARM state): the GBA's ARM7TDMI, and Linux EABI for
 * running the test suite under qemu-arm. Integer only: there is no FPU,
 * and floating point is not implemented yet.
 *
 * r0-r3   arguments and results, caller-saved
 * r4-r10  callee-saved
 * ip      caller-saved (r12): the closure environment and the system
 *         call number travel in it, so the emitter never uses it as
 *         scratch
 * fp      frame base (r11)
 * sp, lr  stack pointer, link register; lr is scratch inside a function
 *         body (the return address is saved in the frame)
 */
enum Arm32Reg {
	R0 = RXX + 1,
	     R1,  R2,  R3,  R4,  R5,  R6,  R7,
	R8,  R9,  R10, FP,  IP,  SP,  LR,

	NGPR = LR - R0 + 1,
	NGPS = R3 - R0 + 1 + 1, /* r0-r3 and ip */
	NCLR = R10 - R4 + 1,
};
MAKESURE(reg_not_tmp, LR < (int)Tmp0);

/* targ.c */
extern int arm32_rsave[];
extern int arm32_rclob[];

/* abi.c */
bits arm32_retregs(Ref, int[2]);
bits arm32_argregs(Ref, int[2]);
void arm32_abi(Fn *);

/* isel.c */
int arm32_encimm(uint32_t);
void arm32_isel(Fn *);

/* emit.c */
void arm32_emitfn(Fn *, FILE *);
void arm32_emitdwarf(Fn *, FILE *);
void arm32_emitstart(FILE *, const char *);
