.POSIX:
.SUFFIXES: .o .c

PREFIX = /usr/local
BINDIR = $(PREFIX)/bin

COMMOBJ  = main.o util.o parse.o sigil_type.o sigil_wide.o sigil_rt.o parse_sigil.o verify.o dwarf.o abi.o cfg.o mem.o ssa.o alias.o load.o \
           copy.o fold.o consteval.o inline.o range.o linrec.o idxwide.o loopfwd.o loopvec.o gvn.o gcm.o egraph.o egrules.o egextract.o ovflin.o simpl.o simpl_mem.o ifopt.o live.o spill.o rega.o rega_cp.o \
           legal.o remat.o licm.o loopdel.o unroll.o slp.o argslot.o sroa.o jthread.o tv.o tveval.o tvsmt.o tvsimd.o tvdata.o tvstruct.o tvstack.o shrink.o emit.o objelf.o ../zork/c/zork.o \
            as/as.o as/as_amd64.o as/as_arm64.o as/as_rv64.o as/as_arm32.o as/as_dwarf.o
AMD64OBJ = amd64/targ.o amd64/sysv.o amd64/isel.o amd64/emit.o amd64/winabi.o
ARM64OBJ = arm64/targ.o arm64/abi.o arm64/abi_va.o arm64/isel.o arm64/emit.o
RV64OBJ  = rv64/targ.o rv64/abi.o rv64/isel.o rv64/emit.o
ARM32OBJ = arm32/targ.o arm32/abi.o arm32/isel.o arm32/emit.o
OBJ      = $(COMMOBJ) $(AMD64OBJ) $(ARM64OBJ) $(RV64OBJ) $(ARM32OBJ)

SRCALL   = $(OBJ:.o=.c)

CC       = cc
# GNU C (__int128), and QBE-style code: unsigned/int loop compares and
# partial compound literals are idioms here, not bugs
CFLAGS   = -std=gnu99 -D_POSIX_C_SOURCE=200809L -O2 -g -Wall -Wextra \
           -Wno-sign-compare -Wno-missing-field-initializers
LDFLAGS  =

# V=1 echoes every command; otherwise one short line per step
V        = 0
SAY      = sh -c 'if [ "$$0" = 1 ]; then shift 2; echo "$$*"; else printf "  %-7s %s\\n" "$$1" "$$2"; fi' $(V)

# Objects record no flags of their own, so the flags they were built with
# live in this stamp: a change to CC, CFLAGS or LDFLAGS removes the objects
# and qbe, and a Makefile edit cannot leave stale objects behind.
FLAGS    = $(CC) $(CFLAGS) $(LDFLAGS)
FSTAMP   = .flags

# The Sigma parts of sigil (srcpos/srcpos.sig) need sigc, and sigc needs a
# sigil, so sigil is built twice (root Makefile, build/sigil):
#   qbe        stage 0: the C stand-ins in srcpos/srcpos_stub.c
#   qbe-sigma  stage 1: srcpos.gen.s, the assembly stage 0 made of the
#              sigIL that sigc made of srcpos.sig
STAGE0OBJ = srcpos/srcpos_stub.o
STAGE1OBJ = srcpos/srcpos_rt.o
SRCPOS_S  = srcpos/srcpos.gen.s

qbe: $(OBJ) $(STAGE0OBJ)
	@$(SAY) LD sigil/$@ $(CC) $(LDFLAGS) -o $@
	@$(CC) $(LDFLAGS) $(OBJ) $(STAGE0OBJ) -o $@

qbe-sigma: $(OBJ) $(STAGE1OBJ) $(SRCPOS_S)
	@$(SAY) LD sigil/$@ $(CC) $(LDFLAGS) -o $@
	@$(CC) $(LDFLAGS) $(OBJ) $(STAGE1OBJ) $(SRCPOS_S) -o $@

.c.o:
	@$(SAY) CC sigil/$@ $(CC) $(CFLAGS) -c $< -o $@
	@$(CC) $(CFLAGS) -c $< -o $@

$(OBJ) $(STAGE0OBJ) $(STAGE1OBJ): $(FSTAMP) all.h ops.h dwarf.h ../zork/c/zork.h srcpos/srcpos.h
parse_sigil.o: parse_vec.inc sigil.h sigil_kw.h
$(AMD64OBJ): amd64/all.h dwarf.h
$(ARM64OBJ): arm64/all.h dwarf.h
$(RV64OBJ): rv64/all.h dwarf.h
$(ARM32OBJ): arm32/all.h dwarf.h
as/as.o as/as_amd64.o as/as_arm64.o as/as_rv64.o as/as_arm32.o as/as_dwarf.o: as/as.h objelf.h
main.o: config.h
egraph.o egrules.o egextract.o: egraph.h

# the stamp is rewritten only when the flags differ, so an unchanged build
# still rebuilds nothing
$(FSTAMP): FORCE
	@if [ "$$(cat $(FSTAMP) 2>/dev/null)" != "$(FLAGS)" ]; then \
		printf '%s\n' "$(FLAGS)" > $(FSTAMP); \
		rm -f $(OBJ) $(STAGE0OBJ) $(STAGE1OBJ) qbe qbe-sigma; \
	fi

config.h:
	@case `uname` in                               \
	*Darwin*)                                      \
		case `uname -m` in                     \
		*arm64*)                               \
			echo "#define Deftgt T_arm64_apple";\
			;;                             \
		*)                                     \
			echo "#define Deftgt T_amd64_apple";\
			;;                             \
		esac                                   \
		;;                                     \
	*)                                             \
		case `uname -m` in                     \
		*aarch64*|*arm64*)                     \
			echo "#define Deftgt T_arm64"; \
			;;                             \
		*riscv64*)                             \
			echo "#define Deftgt T_rv64";  \
			;;                             \
		*)                                     \
			echo "#define Deftgt T_amd64_sysv";\
			;;                             \
		esac                                   \
		;;                                     \
	esac > $@

install: qbe
	mkdir -p "$(DESTDIR)$(BINDIR)"
	install -m755 qbe "$(DESTDIR)$(BINDIR)/qbe"

uninstall:
	rm -f "$(DESTDIR)$(BINDIR)/qbe"

# the object list, for sigcc.mk (sigil built by sigcc)
objs:
	@echo $(OBJ)

clean:
	rm -f *.o */*.o qbe qbe-sigma srcpos/srcpos.gen.sigil srcpos/srcpos.gen.s .flags

clean-gen: clean
	rm -f config.h

check: check-objelf
	../../build/sigc run tools/test.sigs all

check-objelf: qbe
	../../build/sigc run tools/test_objelf.sigs

check-x86_64: qbe
	TARGET=x86_64 ../../build/sigc run tools/test.sigs all

check-arm64: qbe
	TARGET=arm64 ../../build/sigc run tools/test.sigs all

check-rv64: qbe
	TARGET=rv64 ../../build/sigc run tools/test.sigs all

check-amd64_win: qbe
	TARGET=amd64_win ../../build/sigc run tools/test.sigs all

src:
	@echo $(SRCALL)

80:
	@for F in $(SRCALL);                       \
	do                                         \
		awk "{                             \
			gsub(/\\t/, \"        \"); \
			if (length(\$$0) > $@)     \
				printf(\"$$F:%d: %s\\n\", NR, \$$0); \
		}" < $$F;                          \
	done

wc:
	@wc -l $(SRCALL)

.PHONY: objs clean clean-gen check check-objelf check-arm64 check-rv64 check-amd64_win src 80 wc install uninstall FORCE

FORCE:
tv.o tveval.o tvsmt.o tvsimd.o tvdata.o tvstruct.o tvstack.o: tv.h
