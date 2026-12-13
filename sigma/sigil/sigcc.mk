# sigil built by sigcc (run from the repository root by the top-level
# Makefile, `build/sigil`). The host C compiler builds sigil first
# (sigma/sigil/qbe, or qbe-sigma at stage 1); sigcc then compiles the same
# C sources, with that sigil as its backend, and the host C compiler only
# links the result:
#   make -f sigma/sigil/sigcc.mk HOST_SIGIL=sigma/sigil/qbe STAGE=0 TARGET=arm64
# STAGE 0 links the C stand-ins for sigil's Sigma parts
# (srcpos/srcpos_stub.c), STAGE 1 the assembly sigc made of them
# (srcpos/srcpos.gen.s), as sigil's own Makefile does.

SIGCC      ?= build/sigcc
HOST_SIGIL ?= sigma/sigil/qbe
STAGE      ?= 0
TARGET     ?= amd64
LINKCC     ?= cc
OUT        ?= build/sigil

SRC  := sigma/sigil
D    := build/sigil-sigcc/$(TARGET)
# filter: an older make (CI: 4.3) can print "make[N]: ..." lines into this
OBJ  := $(filter %.o,$(shell MAKEFLAGS= $(MAKE) --no-print-directory -s -C $(SRC) objs 2>/dev/null))
OBJS := $(addprefix $(D)/,$(subst ../zork/c/,zork/,$(OBJ)))
HDRS := $(wildcard $(SRC)/*.h $(SRC)/*/*.h $(SRC)/*.inc) sigma/zork/c/zork.h

ifeq ($(STAGE),1)
STAGEOBJ := $(D)/srcpos/srcpos_rt.o $(SRC)/srcpos/srcpos.gen.s
else
STAGEOBJ := $(D)/srcpos/srcpos_stub.o
endif

# a new sigcc or a new backend is a new compiler: both rebuild every object
CCDEPS := $(HDRS) $(SIGCC) $(HOST_SIGIL)
SIGCC_C = SIGIL=$(abspath $(HOST_SIGIL)) $(SIGCC) -c -O2 --sigil-target=$(TARGET) \
          -D_POSIX_C_SOURCE=200809L -o $@ $<

V   ?= 0
SAY  = sh -c 'if [ "$$0" = 1 ]; then shift 2; echo "$$*"; else printf "  %-7s %s\\n" "$$1" "$$2"; fi' $(V)

# sigcc's objects are not position independent: a non-PIE link
$(OUT): $(OBJS) $(STAGEOBJ)
	@$(SAY) LD $@ $(LINKCC) -no-pie -o $@ $^
	@$(LINKCC) -no-pie -o $@.tmp $^ && mv $@.tmp $@

$(D)/zork/zork.o: sigma/zork/c/zork.c $(CCDEPS)
	@mkdir -p $(@D)
	@$(SAY) SIGCC $@ $(SIGCC_C)
	@$(SIGCC_C)

$(D)/%.o: $(SRC)/%.c $(CCDEPS)
	@mkdir -p $(@D)
	@$(SAY) SIGCC $@ $(SIGCC_C)
	@$(SIGCC_C)
