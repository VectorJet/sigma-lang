/*
 * sigil/sigil_kw.h — the words of sigIL: the one list both readers of the
 * text take them from. sigil's parser (parse_sigil.c) includes it as
 * X-macros; tools/compiler-tools/gen_sigil_kw.sigs writes it into
 * sigma/compiler/interp/sigil_kw.sig for the interpreter. A new word goes
 * here, and the generator is run again (tools/tasks/interp.sigs fails while
 * the two disagree).
 *
 *   KW(word, NAME)  a reserved word: sigil's token TOK_NAME, the
 *                   interpreter's K_NAME
 *   KA(word, NAME)  another spelling of the reserved word NAME
 *   CW(word, NAME)  a contextual word: an identifier to sigil, which compares
 *                   it where it is allowed; the interpreter's K_NAME
 *
 * One entry a line, in this form: the generator reads the lines. The
 * integer types (iN, uN, bool) are read by rule, not listed.
 */
#ifndef KW
#define KW(w, N)
#endif
#ifndef KA
#define KA(w, N)
#endif
#ifndef CW
#define CW(w, N)
#endif

/* declarations */
KW(pub, PUB)
KW(weak, WEAK)
KW(noinline, NOINLINE)
KW(func, FUNC)
KW(type, TYPE)
KW(const, CONST)
KW(data, DATA)
KW(skip, SKIP)
KW(addr, ADDR)
KW(true, TRUE)
KW(false, FALSE)
KW(to, TO)
KW(env, ENV)
KW(x, X)

/* terminators */
KW(ret, RET)
KW(jmp, JMP)
KW(jnz, JNZ)
KW(hlt, HLT)
KA(halt, HLT)
KW(switch, SWITCH)

/* types */
KW(void, VOID)
KW(int, INTKW)
KW(char, CHAR)
KW(f32, F32)
KW(f64, F64)
KW(ptr, PTR)
KW(union, UNION)

/* instructions */
KW(add, ADD)
KW(sub, SUB)
KW(mul, MUL)
KW(umulh, UMULH)
KW(smulh, SMULH)
KW(div, DIV)
KW(udiv, UDIV)
KW(rem, REM)
KW(urem, UREM)
KW(neg, NEG)
KW(clz, CLZ)
KW(ctz, CTZ)
KW(popcnt, POPCNT)
KW(not, NOT)
KW(and, AND)
KW(or, OR)
KW(xor, XOR)
KW(shl, SHL)
KW(shr, SHR)
KW(sar, SAR)
KW(ceq, CEQ)
KW(cne, CNE)
KW(cslt, CSLT)
KW(csle, CSLE)
KW(csgt, CSGT)
KW(csge, CSGE)
KW(cult, CULT)
KW(cule, CULE)
KW(cugt, CUGT)
KW(cuge, CUGE)
KW(load, LOAD)
KW(store, STORE)
KW(alloca, ALLOCA)
KW(offset, OFFSET)
KW(field, FIELD)
KW(elem, ELEM)
KW(bitcast, BITCAST)
KW(zext, ZEXT)
KW(sext, SEXT)
KW(trunc, TRUNC)
KW(fptosi, FPTOSI)
KW(fptoui, FPTOUI)
KW(sitofp, SITOFP)
KW(uitofp, UITOFP)
KW(fext, FEXT)
KW(ftrunc, FTRUNC)
KW(copy, COPY)
KW(prov, PROV)
KW(phi, PHI)
KW(call, CALL)
KW(syscall, SYSCALL)
KW(trap, TRAP)
KW(barrier, BARRIER)
KW(prefetch, PREFETCH)
KW(atomic, ATOMIC)
KW(chk, CHK)
KW(bounds, BOUNDS)
KW(null, NULL)
KW(align, ALIGN)
KW(range, RANGE)
KW(vastart, VASTART)
KW(vaarg, VAARG)

/* contextual words */
CW(loc, LOC)
CW(file, FILE)
CW(static, STATIC)
CW(thread, THREAD)
CW(volatile, VOLATILE)
CW(packed, PACKED)
CW(overlap, OVERLAP)
CW(b, B)
CW(compare_exchange, COMPARE_EXCHANGE)

#undef KW
#undef KA
#undef CW
