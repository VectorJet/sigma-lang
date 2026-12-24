# ═════════════════════════════════════════════════════════════════════════════
# Sigma: the bootstrap, and nothing else
# ═════════════════════════════════════════════════════════════════════════════
# make gets a fresh tree, on any supported distro, from nothing to a working
# toolchain; everything after that (every test, lint, format, doc and asset
# step) is a SigScript under tools/tasks, run with `build/sigc run`.
#
#   make install-deps <distro>   the host packages: C compiler, nasm, the
#                                amd64/arm64/rv64 Linux and ARM bare-metal
#                                cross toolchains, qemu-user, gdb
#   make                         the bootstrap, in order:
#       1. bootstrap/legacy/build/sigc   the bootstrap compiler (nasm seed)
#       2. build/sigcc                   sigcc, Sigma's C compiler (C -> sigIL)
#       3. build/sigil                   sigil, the sigIL backend (stage 0),
#                                        built by the host C compiler and
#                                        then again by sigcc
#       4. build/sigc                    the Sigma compiler (from the
#                                        bootstrap compiler, then itself);
#                                        sigil is rebuilt as stage 1 with it
#       5. build/sigld                   sigld, Sigma's linker; from here on
#                                        every link in the tree uses it
#   make test                    every test (tools/tasks/test.sigs)
#   make ci                      the CI / pre-push gate (tools/tasks/ci.sigs)
#   make install [PREFIX=...]    the toolchain under PREFIX/lib/sigma (after make)
#   make uninstall | clean
#
# One task alone: build/sigc run tools/tasks/<task>.sigs (the sigil gates:
# tools/tasks/sigil/<gate>.sigs). CI_JOBS caps the suites run at once.
.DEFAULT_GOAL := all

# parallel by default: the bootstrap is ~200 independent C/Sigma compiles
ifeq ($(filter -j%,$(MAKEFLAGS)),)
MAKEFLAGS += -j$(shell sh tools/compiler-tools/jobs.sh 2>/dev/null || echo 4)
endif

# V=1 echoes every command; otherwise one short line per step, and no
# make[N]: Entering directory chatter from the sub-makes
V ?= 0
SAY = sh -c 'if [ "$$0" = 1 ]; then shift 2; echo "$$*"; else printf "  %-7s %s\\n" "$$1" "$$2"; fi' $(V)
MAKEFLAGS += --no-print-directory
export V

all: build/sigcc build/sigil build/sigc build/sigld tool-runners build/sig

# std's fmt and nit drivers, prebuilt (tools/compiler-tools/tool-runner.sh):
# sigc fmt / sigc nit never compile one at first use
tool-runners: build/sigc build/sigil build/sigld
	@sh tools/compiler-tools/tool-runner.sh fmt nit doc

# ─── Installation ─────────────────────────────────────────────────────────

PREFIX ?= /usr/local
BINDIR ?= $(PREFIX)/bin
LIBDIR ?= $(PREFIX)/lib
SIGMA_ROOT ?= $(LIBDIR)/sigma
SIGMA_TOOLS := sigc sigcc sigil sigld

# sigc discovers its companion tools, runtime and standard library relative
# to <root>/build/sigc. Keep that layout under lib/sigma and put small launchers
# in BINDIR; the launchers exec the real binaries so /proc/self/exe still
# resolves to the relocatable toolchain root.
#
# std and term ship prebuilt (sigc build lib; build.sig's libsig_<arch> is the
# same package for the dev tree): libsig.a, the interfaces and a manifest in
# <root>/libsig/<arch>, so an installed sigc never compiles or caches them.
# The root is staged beside the old one and swapped in whole, so nothing from
# an earlier install is left behind: in particular the std cache older
# installs kept in <root>/.sigma-cache. libsig compiles in a cache of its own
# inside the stage (SIGMA_CACHE), never the checkout's .sigma-cache, so a
# `sudo make install` leaves no root-owned files in the tree.
LIBSIG_ARCH ?= $(if $(filter aarch64 arm64,$(shell uname -m)),arm64,$(if $(filter riscv64,$(shell uname -m)),rv64,amd64))
# What an installed root keeps besides the tools and libsig: the runtime,
# sigcc's headers, and the sources libsig does not cover: gba (arm32 only).
# (sigc reads the @build settings schema from std.build's interface in
# libsig when std/build.sig is not there: driver.sig, fc_schema.) std's tool
# drivers (sigc build/fmt/nit/test) are compiled here into build/tools/
# (runner.sig, tool_prebuilt), so no std or term source is installed.
SIGMA_SOURCES := runtime sigma/sigcc/include sigma/lib/gba sigma/lib/gba.sig
SIGMA_TOOL_DRIVERS := build fmt nit test doc

# the modules: sigma/lib/LIBSIG, which build.sig's libsig_<arch> reads too
LIBSIG_FLAGS := --name sig $(shell sed -n 's/^\(only\|exclude\) \(.*\)/--\1 \2/p' sigma/lib/LIBSIG)

# install builds nothing, so `make && sudo make install` writes no root-owned
# file in the checkout: run make first
install:
	@set -e; \
	for tool in $(SIGMA_TOOLS); do \
		[ -x "build/$$tool" ] || { echo "make install: build/$$tool is missing; run make first" >&2; exit 1; }; \
	done; \
	root="$(DESTDIR)$(SIGMA_ROOT)"; bindir="$(DESTDIR)$(BINDIR)"; stage="$$root.new.$$$$"; \
	rm -rf "$$stage"; install -d "$$stage/build" "$$bindir"; \
	for tool in $(SIGMA_TOOLS); do install -m 755 "build/$$tool" "$$stage/build/$$tool"; done; \
	for tree in $(SIGMA_SOURCES); do \
		find "$$tree" -type d -name .sigma-cache -prune -o -type f -print | \
		while IFS= read -r file; do install -D -m 644 "$$file" "$$stage/$$file"; done; \
	done; \
	SIGMA_CACHE="$$stage/.build-cache" build/sigc build lib sigma/lib -o "$$stage/libsig/$(LIBSIG_ARCH)" \
		-t $(LIBSIG_ARCH) -O2 --dynamic --no-receipt $(LIBSIG_FLAGS) --source-base sigma/lib=../../sigma/lib/; \
	install -d "$$stage/build/tools"; \
	for t in $(SIGMA_TOOL_DRIVERS); do \
		SIGMA_CACHE="$$stage/.build-cache" build/sigc -t $(LIBSIG_ARCH) sigma/lib/std/$$t/driver.sig --whole -O1 \
			-L "$(CURDIR)/" -L "$(CURDIR)/sigma/compiler/core" --no-receipt -o "$$stage/build/tools/$$t.runner"; \
	done; \
	rm -rf "$$stage/.build-cache"; \
	mv "$$stage/libsig/$(LIBSIG_ARCH)/tools.id" "$$stage/build/tools.id"; \
	printf 'libsig: %s modules for %s\n' "$$(grep -c -v '^#' "$$stage/libsig/$(LIBSIG_ARCH)/libsig.manifest")" $(LIBSIG_ARCH); \
	chmod -R a+rX "$$stage"; \
	if [ -d "$$root/.sigma-cache" ]; then \
		printf 'Removing the old system-wide std cache %s/.sigma-cache\n' "$$root"; \
		rm -rf "$$root/.sigma-cache"; \
	fi; \
	rm -rf "$$root.old"; if [ -e "$$root" ]; then mv "$$root" "$$root.old"; fi; \
	mv "$$stage" "$$root"; rm -rf "$$root.old"; \
	for tool in $(SIGMA_TOOLS); do \
		{ printf '%s\n' '#!/bin/sh'; printf 'exec "%s/build/%s" "$$@"\n' "$(SIGMA_ROOT)" "$$tool"; } > "$$bindir/$$tool"; \
		chmod 755 "$$bindir/$$tool"; \
	done; \
	printf 'Installed Sigma tools to %s (launchers in %s)\n' "$(SIGMA_ROOT)" "$(BINDIR)"; \
	if [ -x build/sig ]; then \
		install -m 755 build/sig "$$bindir/sig.new.$$$$" && mv -f "$$bindir/sig.new.$$$$" "$$bindir/sig"; \
		printf 'Installed sig, the whole toolchain in one file, to %s/sig\n' "$(BINDIR)"; \
	fi

uninstall:
	rm -f "$(DESTDIR)$(BINDIR)/sigc" "$(DESTDIR)$(BINDIR)/sigcc" \
	      "$(DESTDIR)$(BINDIR)/sigil" "$(DESTDIR)$(BINDIR)/sigld" "$(DESTDIR)$(BINDIR)/sig"
	rm -rf "$(DESTDIR)$(SIGMA_ROOT)"

# ─── make install-deps <distro> ────────────────────────────────────────────
# The host toolchain the bootstrap and the test suites need: a C compiler,
# nasm (the bootstrap), the Linux cross compilers for amd64/arm64/rv64,
# the ARM bare-metal toolchain (GBA, ARMv4T fixtures), qemu-user and a
# multi-arch gdb. Run as root or with sudo; DISTRO=... works too.
#   alpine (x86_64, aarch64), arch, fedora, debian (ubuntu), void, gentoo
# Extra words add more:
#   make install-deps <distro> dev    developer tools too: perf, time,
#                                     valgrind, strace, ltrace, hyperfine,
#                                     clang/lld/llvm, gdb, ccache, ...
#                                     qemu's build deps, and pandoc +
#                                     typst for the book PDF (sigc book),
#                                     and mGBA, Xvfb and gbafix for the GBA
#                                     ROM tests (tools/tasks/gba.sigs)
#   make install-deps <distro> qemu   qemu-user with TCG plugins, built from
#                                     a shallow clone on half the cores
#                                     (tools/dev/build-qemu.sh; implies dev)
DEPS_DISTROS := alpine arch fedora debian ubuntu void gentoo
DEPS_EXTRAS  := dev qemu
DISTRO ?= $(firstword $(filter $(DEPS_DISTROS),$(MAKECMDGOALS)))
DEPS_DEV   := $(if $(filter dev qemu,$(MAKECMDGOALS)),1)
DEPS_QEMU  := $(if $(filter qemu,$(MAKECMDGOALS)),1)
HOSTM  := $(shell uname -m)
SUDO   ?= $(if $(filter 0,$(shell id -u)),,sudo)

# per-distro packages; Debian has no cross package for the host's own triple
# (its native gcc is that one)
DEB_HOST     := $(subst x86_64,x86-64,$(HOSTM))
DEB_ARCH     := $(subst aarch64,arm64,$(subst x86_64,amd64,$(HOSTM)))
DEPS_debian  := build-essential nasm git zstd qemu-user gdb-multiarch \
	$(filter-out gcc-$(DEB_HOST)-linux-gnu,gcc-aarch64-linux-gnu gcc-riscv64-linux-gnu gcc-x86-64-linux-gnu) \
	$(filter-out libc6-dev-$(DEB_ARCH)-cross,libc6-dev-arm64-cross libc6-dev-riscv64-cross libc6-dev-amd64-cross) \
	gcc-arm-linux-gnueabihf gcc-arm-none-eabi binutils-arm-none-eabi libnewlib-arm-none-eabi
DEPS_arch    := base-devel nasm git zstd qemu-user gdb \
	aarch64-linux-gnu-gcc riscv64-linux-gnu-gcc arm-none-eabi-gcc arm-none-eabi-binutils arm-none-eabi-newlib
DEPS_fedora  := gcc make nasm git zstd qemu-user gdb \
	gcc-aarch64-linux-gnu gcc-riscv64-linux-gnu gcc-x86_64-linux-gnu \
	arm-none-eabi-gcc-cs arm-none-eabi-binutils-cs arm-none-eabi-newlib
DEPS_alpine  := build-base nasm git zstd bash gdb-multiarch \
	qemu-aarch64 qemu-x86_64 qemu-riscv64 qemu-arm \
	gcc-arm-none-eabi binutils-arm-none-eabi newlib-arm-none-eabi
# Void packages cross toolchains for x86_64 hosts only (no cross-x86_64-*)
DEPS_void    := base-devel nasm git zstd gdb-multiarch \
	qemu-user-aarch64 qemu-user-amd64 qemu-user-riscv64 qemu-user-arm \
	$(if $(filter x86_64,$(HOSTM)),cross-aarch64-linux-gnu cross-riscv64-linux-gnu cross-arm-none-eabi)
DEPS_gentoo  := dev-lang/nasm dev-vcs/git app-arch/zstd sys-devel/crossdev dev-debug/gdb app-emulation/qemu

# `dev`: profiling/debugging tools, LLVM (clang/lld/llvm-objcopy also stand in
# for a missing x86-64 cross toolchain in the bootstrap, x86tools.sh) and
# what tools/dev/build-qemu.sh needs (ninja, glib, pkg-config, flex, bison)
DEV_debian   := linux-perf time valgrind strace ltrace hyperfine ccache \
	clang lld llvm binutils-multiarch file less htop bc python3 python3-venv \
	ninja-build pkg-config libglib2.0-dev flex bison \
	pandoc curl xz-utils mgba-qt xvfb imagemagick
DEV_arch     := perf time valgrind strace ltrace hyperfine ccache clang lld llvm \
	file htop bc python ninja pkgconf glib2 flex bison \
	pandoc-cli typst mgba-qt xorg-server-xvfb imagemagick
DEV_fedora   := perf time valgrind strace ltrace hyperfine ccache clang lld llvm \
	file htop bc python3 ninja-build pkgconf glib2-devel flex bison \
	pandoc typst xorg-x11-server-Xvfb ImageMagick
DEV_alpine   := perf valgrind strace ltrace hyperfine ccache clang lld llvm \
	file htop bc python3 ninja pkgconf glib-dev flex bison linux-headers \
	coreutils findutils grep sed gawk diffutils util-linux \
	pandoc-cli typst mgba-qt xvfb-run imagemagick
DEV_void     := perf time valgrind strace ltrace hyperfine ccache clang lld llvm \
	file htop bc python3 ninja pkg-config glib-devel flex bison \
	pandoc typst mgba-qt xvfb-run ImageMagick
DEV_gentoo   := dev-util/perf sys-process/time dev-debug/valgrind dev-debug/strace \
	dev-debug/ltrace app-benchmarks/hyperfine dev-util/ccache llvm-core/clang \
	llvm-core/lld dev-build/ninja dev-libs/glib \
	app-text/pandoc-bin app-text/typst games-emulation/mgba x11-misc/xvfb-run \
	media-gfx/imagemagick

install-deps:
	@test -n "$(DISTRO)" || { echo "usage: make install-deps <$(DEPS_DISTROS)>"; exit 2; }
	@case "$(DISTRO)" in \
	debian|ubuntu) $(SUDO) apt-get update && $(SUDO) apt-get install -y $(DEPS_debian) $(if $(DEPS_DEV),$(DEV_debian)) && \
		{ [ -z "$(DEPS_DEV)" ] || command -v typst >/dev/null || \
		  curl -fsSL https://github.com/typst/typst/releases/latest/download/typst-$(HOSTM)-unknown-linux-musl.tar.xz | \
		  $(SUDO) tar -xJ -C /usr/local/bin --strip-components=1 typst-$(HOSTM)-unknown-linux-musl/typst; };; \
	arch)   $(SUDO) pacman -S --needed --noconfirm $(DEPS_arch) $(if $(DEPS_DEV),$(DEV_arch)); \
		[ "$(HOSTM)" = x86_64 ] || echo "note: x86_64-linux-gnu-gcc is in the AUR on non-x86 Arch";; \
	fedora) $(SUDO) dnf install -y $(DEPS_fedora) $(if $(DEPS_DEV),$(DEV_fedora)); \
		echo "note: Fedora's cross gcc has no target glibc; -static cross links need a sysroot (see docs)"; \
		[ -z "$(DEPS_DEV)" ] || command -v mgba-qt >/dev/null || echo "note: Fedora packages no mGBA; the GBA ROM tests skip without mgba-qt (https://mgba.io)";; \
	alpine) $(SUDO) apk add $(DEPS_alpine) $(if $(DEPS_DEV),$(DEV_alpine)); \
		echo "note: Alpine packages no Linux-target cross gcc; the cross suites skip targets without one (or install a musl-cross toolchain)";; \
	void)   $(SUDO) xbps-install -Sy $(DEPS_void) $(if $(DEPS_DEV),$(DEV_void)); \
		[ "$(HOSTM)" = x86_64 ] || echo "note: Void packages no cross gcc for $(HOSTM) hosts; the cross suites skip targets without one";; \
	gentoo) $(SUDO) emerge --noreplace $(DEPS_gentoo) $(if $(DEPS_DEV),$(DEV_gentoo)) && \
		for t in aarch64-unknown-linux-gnu riscv64-unknown-linux-gnu x86_64-pc-linux-gnu arm-none-eabi; do \
			[ "$$t" = "$(HOSTM)-pc-linux-gnu" ] || $(SUDO) crossdev --stable -t $$t || exit 1; done; \
		echo "note: set QEMU_USER_TARGETS=\"aarch64 x86_64 riscv64 arm\" for app-emulation/qemu"; \
		[ -z "$(DEPS_DEV)" ] || echo "note: set USE=gui for games-emulation/mgba (mgba-qt, the GBA ROM tests)";; \
	*) echo "install-deps: unknown distro $(DISTRO) ($(DEPS_DISTROS))"; exit 2;; \
	esac
	@# the suites call the host's own toolchain as <arch>-linux-gnu-*, the name
	@# Debian gives its native gcc; elsewhere alias the native tools to it
	@if ! command -v $(HOSTM)-linux-gnu-gcc >/dev/null 2>&1; then \
		for t in gcc as ld readelf objdump; do \
			$(SUDO) ln -sf "$$(command -v $$t)" /usr/local/bin/$(HOSTM)-linux-gnu-$$t || exit 1; \
		done; \
		echo "install-deps: aliased the native toolchain as $(HOSTM)-linux-gnu-* in /usr/local/bin"; \
	fi
	@$(if $(DEPS_DEV),SUDO="$(SUDO)" sh tools/dev/build-gbafix.sh,:)
	@$(if $(DEPS_QEMU),SUDO="$(SUDO)" sh tools/dev/build-qemu.sh,:)

# `make install-deps debian`: the distro name is an argument, not a target
$(DEPS_DISTROS) $(DEPS_EXTRAS):
	@:

# ─── 1. The bootstrap compiler (bootstrap/legacy: the nasm seed) ──────────

bootstrap/legacy/build/sigc:
	@$(SAY) SEED $@ cd bootstrap/legacy \&\& bash build.sh
	@cd bootstrap/legacy && bash build.sh

# ─── 2. sigcc: Sigma's C compiler (C -> sigIL) ──────────────────────────────
# Built with the host C compiler; it emits sigIL only.

SIGCC_SRC := $(wildcard sigma/sigcc/*.c) $(wildcard sigma/sigcc/*.h) sigma/zork/c/zork.c sigma/zork/c/zork.h \
             $(wildcard sigma/sigcc/include/*.h)

build/sigcc: $(SIGCC_SRC)
	@mkdir -p build
	@$(SAY) CC $@ $(CC) -std=c11 -g -fno-common -Wall -Wno-switch -DSIGCC_INCLUDE_DIR=\\\"$(abspath sigma/sigcc/include)\\\" -Isigma/zork/c -o $@ $(wildcard sigma/sigcc/*.c) sigma/zork/c/zork.c
	@$(CC) -std=c11 -g -fno-common -Wall -Wno-switch -DSIGCC_INCLUDE_DIR=\"$(abspath sigma/sigcc/include)\" -Isigma/zork/c -o $@ $(wildcard sigma/sigcc/*.c) sigma/zork/c/zork.c

# ─── 3. sigil: the sigIL backend (QBE + sigIL parser) ───────────────────────
# Built twice: the host C compiler builds sigma/sigil/qbe (SIGIL_CC=... for
# another), then sigcc compiles the same sources with that sigil as its
# backend (sigma/sigil/sigcc.mk), and build/sigil is sigcc's. The host C
# compiler only links it.

SIGIL_SRC := $(wildcard sigma/sigil/*.c) $(wildcard sigma/sigil/*.h) $(wildcard sigma/sigil/*.inc) \
             $(wildcard sigma/sigil/*/*.c) $(wildcard sigma/sigil/*/*.h) \
             $(wildcard sigma/sigil/*/*.sig) \
             sigma/zork/c/zork.c sigma/zork/c/zork.h

SIGIL_CC ?= cc

# Objects built by a different compiler are not rebuilt by sigil's Makefile
# on its own, so a change of compiler cleans it.
build/sigil-cc.stamp: FORCE
	@mkdir -p build
	@if [ "$$(cat $@ 2>/dev/null)" != "$(SIGIL_CC)" ]; then \
		$(MAKE) -C sigma/sigil clean >/dev/null; \
		echo "$(SIGIL_CC)" > $@; \
	fi

# Parts of sigil are Sigma (sigma/sigil/srcpos), which takes a sigc, which
# takes a sigil. Stage 0 links C stand-ins for them; with a build/sigc it
# compiles srcpos.sig to sigIL, stage 0 turns that into assembly, and stage
# 1 links it. A tree with no build/sigc gets stage 0 (build/sigil.stage0
# marks it), and building build/sigc then replaces it with stage 1.
SIGIL_BY_SIGCC = $(MAKE) -f sigma/sigil/sigcc.mk TARGET=$(SIGLD_HOST) LINKCC="$(SIGIL_CC)" OUT=$@

build/sigil: $(SIGIL_SRC) sigma/sigil/Makefile sigma/sigil/sigcc.mk build/sigil-cc.stamp build/sigcc
	@mkdir -p build
	@$(MAKE) -C sigma/sigil CC="$(SIGIL_CC)" qbe
	@if [ -x build/sigc ]; then \
		SIGIL=$(CURDIR)/sigma/sigil/qbe build/sigc sigma/sigil/srcpos/srcpos.sig --freestanding -S \
			-o sigma/sigil/srcpos/srcpos.gen.sigil > build/srcpos.log 2>&1 \
			|| { cat build/srcpos.log >&2; echo "build/sigil: sigc could not compile srcpos.sig" >&2; exit 1; }; \
		sigma/sigil/qbe sigma/sigil/srcpos/srcpos.gen.sigil > sigma/sigil/srcpos/srcpos.gen.s || exit 1; \
		$(MAKE) -C sigma/sigil CC="$(SIGIL_CC)" qbe-sigma || exit 1; \
		$(SIGIL_BY_SIGCC) HOST_SIGIL=sigma/sigil/qbe-sigma STAGE=1 || exit 1; \
		rm -f build/sigil.stage0; \
	else \
		$(SIGIL_BY_SIGCC) HOST_SIGIL=sigma/sigil/qbe STAGE=0 || exit 1; \
		touch build/sigil.stage0; \
		echo "build/sigil: stage 0 (no build/sigc yet; sigIL loc positions are ignored)"; \
	fi

FORCE:

# ─── 4. The Sigma compiler (book 32.4: Phase 1) ─────────────────────────────
# A tree with no build/sigc is built from the bootstrap compiler by
# tools/compiler-tools/sigc0.sh (frozen seed-dialect compiler, then the
# current one); after that the root build.sig rebuilds it (`build/sigc
# --build sigc`), cached by content, so an up to date compiler costs one short
# pass. The cold path records sigc0.sh's steps as build.sig's
# (SIGMA_BUILD_ADOPT=1, after sigil's stage 1 rebuild, one of their inputs),
# so the first --build does not run them again. SIGC_REBUILD= skips even that.  The clean-tree bootstrap compiler
# invokes build/sigil as its backend, so build that stage-0 companion before
# sigc0.sh.  Keeping this in the graph also makes `make -j build/sigc` safe.

SIGC_REBUILD ?= FORCE
build/sigc: $(SIGC_REBUILD) bootstrap/legacy/build/sigc build/sigil
	@if [ -x build/sigc ]; then build/sigc --build sigc; else sh tools/compiler-tools/sigc0.sh && touch build/.sigc-adopt; fi
	@if [ -f build/sigil.stage0 ]; then touch sigma/sigil/srcpos/srcpos.sig && $(MAKE) build/sigil; fi
	@# after the stage 1 sigil (an input of the steps): record sigc0.sh's work
	@if [ -f build/.sigc-adopt ]; then SIGMA_BUILD_ADOPT=1 build/sigc --build sigc >/dev/null && rm -f build/.sigc-adopt; fi


# ─── 5. sigld: Sigma's linker (sigma/sigld, written in Sigma) ─────────────
# Built by build/sigc for the host, linked by the target gcc (SIGLD=none: no
# sigld exists yet to link it). After this, sigc links every program with it
# (book A.10) and so do the task scripts (tools/lib/sigil.sigs).

SIGLD_HOST := $(if $(filter aarch64 arm64,$(shell uname -m)),arm64,$(if $(filter riscv64,$(shell uname -m)),rv64,amd64))
SIGLD_SRC := $(wildcard sigma/sigld/*.sig) $(wildcard sigma/sigld/ld/*.sig)

build/sigld: $(SIGLD_SRC) | build/sigc
	@$(SAY) SIGC $@ SIGLD=none build/sigc sigma/sigld/main.sig -t $(SIGLD_HOST) -O1 -o $@
	@SIGLD=none build/sigc sigma/sigld/main.sig -t $(SIGLD_HOST) -O1 -o $@

# ─── 6. sig: the whole toolchain in one executable (tools/sig/link.sh) ──────
# sigc's modules with cli/sig.sig as the root, sigil and sigcc linked in.
# Self-contained: copy it anywhere (make install puts it in BINDIR); outside
# a checkout it unpacks the tree it carries into ~/.cache/sigma once.

SIG_SRC := sigma/sig/tools.c sigma/sig/sig.h sigma/compiler/cli/sig.sig tools/sig/link.sh tools/sig/pack.c $(SIGLD_SRC) \
           $(shell find runtime sigma/lib sigma/sigcc/include -type f -not -path "*/.sigma-cache/*")

build/sig: $(SIG_SRC) $(SIGCC_SRC) build/sigc build/sigil
	@$(SAY) LINK $@ sh tools/sig/link.sh
	@sh tools/sig/link.sh

# ─── Tasks ─────────────────────────────────────────────────────────────────

# under sigc's live progress footer (sigma/compiler/driver/progress.sig)
SIGS := build/sigc progress build/sigc run

test: all
	@$(SIGS) tools/tasks/test.sigs

ci: all
	@$(SIGS) tools/tasks/ci.sigs

clean:
	rm -rf build/sig build/sig.d build/sigil build/sigil.stage0 build/sigil-cc.stamp build/sigil-sigcc build/sigcc build/sigld build/gates build/test
	$(MAKE) -C sigma/sigil clean

.PHONY: tool-runners all test ci clean install uninstall install-deps $(DEPS_DISTROS) FORCE
