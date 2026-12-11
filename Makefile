# Portfolio OS v3.0: one explicit, nonrecursive source build.
# These rules are the whole system: they compile every object from src/ and
# stage every installed file under build/, which `install` copies into the
# sourced devkit.
.DEFAULT_GOAL := all
.DELETE_ON_ERROR:
.SUFFIXES:
SHELL := /bin/sh

HOSTCC ?= cc
SOURCE_DATE_EPOCH ?= 1789344000
export TDO_DEVKIT_PATH HOSTCC SOURCE_DATE_EPOCH
export LC_ALL := C
export TZ := UTC

# The only SDK inputs are these tools, never installed ARM objects or archives.
# Bare names on purpose: PATH is set up below (or by activate-env) to put the
# chosen devkit first, so these resolve to that devkit's binaries. Override
# individual tools per invocation if ever needed (make ARMCC=...).
ARMCC = armcc
ARMASM = armasm
ARMLINK = armlink
ARMLIB = armlib
MODBIN = modbin
TDT = 3dt

# Like the devkit's own Makefile: when the caller has given no devkit path
# (not via sourced activate-env, command line, or environment), discover the
# intended devkit from a .devkit-path file next to this Makefile. There is no
# other fallback: an unknown devkit is an error for every goal that needs one.
# Emptiness, not origin, decides: `export TDO_DEVKIT_PATH` above defines the
# variable as empty with origin `file` on make >= 4.4.
ifeq ($(strip $(TDO_DEVKIT_PATH)),)
devkit_path_file := $(dir $(abspath $(lastword $(MAKEFILE_LIST)))).devkit-path
ifneq ($(wildcard $(devkit_path_file)),)
TDO_DEVKIT_PATH := $(patsubst %/,%,$(strip $(shell cat "$(devkit_path_file)")))
endif
endif

ifneq ($(strip $(filter-out help clean,$(if $(MAKECMDGOALS),$(MAKECMDGOALS),all))),)
ifeq ($(strip $(TDO_DEVKIT_PATH)),)
$(error TDO_DEVKIT_PATH is empty; source the intended 3do-devkit/activate-env or write the devkit root to .devkit-path)
endif
BUILD_DATE := $(shell date -u -d '@$(SOURCE_DATE_EPOCH)' +%Y-%m-%dT%H:%M:%SZ)
ifeq ($(strip $(BUILD_DATE)),)
$(error cannot format SOURCE_DATE_EPOCH as UTC)
endif
endif

# Put the chosen devkit's tools first on PATH for every recipe, in
# activate-env's order (compiler, tools, buildtools). Unconditional on
# purpose: a shell with TDO_DEVKIT_PATH set is not trusted to have the devkit
# first -- stray same-name binaries exist on developer hosts (an
# npm-installed 3dt was found shadowing the devkit's on this machine), and
# these bare-name tool references must never resolve to them.
ifneq ($(strip $(TDO_DEVKIT_PATH)),)
export PATH := $(TDO_DEVKIT_PATH)/bin/compiler/linux:$(TDO_DEVKIT_PATH)/bin/tools/linux:$(TDO_DEVKIT_PATH)/bin/buildtools/linux:$(PATH)
endif

.PHONY: all system libs check-tools install clean help bangon certify cdrom
all: system libs
check-tools:
	set -eu; sdk="$(TDO_DEVKIT_PATH)"; \
	for t in armcc armasm armlink armlib modbin 3dt; do \
	  p=$$(command -v "$$t") || { printf 'SDK tool not on PATH: %s\n' "$$t" >&2; exit 1; }; \
	  case "$$p" in "$$sdk"/*) ;; *) printf 'PATH %s resolves to %s, not under %s\n' "$$t" "$$p" "$$sdk" >&2; exit 1;; esac; \
	done; \
	for o in --revision --workspace --sign --reset --maxusecs; do \
	  $(MODBIN) --help 2>&1 | grep -q -- "$$o" || { printf 'installed modbin lacks %s\n' "$$o" >&2; exit 1; }; done; \
	$(TDT) --help 2>&1 | grep -q sign-file || { printf 'installed 3dt lacks sign-file\n' >&2; exit 1; }; \
	$(TDT) --help 2>&1 | grep -q encrypt-file || { printf 'installed 3dt lacks encrypt-file\n' >&2; exit 1; }; \
	printf '%s\n' 'SDK tools and required capabilities present'
# Staged products are copied into the sourced devkit as-is: build/output/System/ holds
# the System overlay; build/output/ also holds public archives and startup objects.
# install copies whatever is staged, so it asserts the staged set first: a
# leftover from a removed or renamed rule would otherwise be deployed silently.
# Removing an artifact needs `make clean`; make never deletes a stale output.
install: all
	set -eu; sdk="$(TDO_DEVKIT_PATH)"; \
	test -d "$$sdk/takeme/System" || { printf 'not a devkit root: %s\n' "$$sdk" >&2; exit 1; }; \
	n=$$(find build/output/System -type f | wc -l); m=$$(ls build/output/*.lib build/output/*.o | wc -l); \
	test "$$n" -eq 127 || { printf 'staged System set is %s files, expected 127 (run make clean)\n' "$$n" >&2; exit 1; }; \
	test "$$m" -eq 18 || { printf 'staged SDK set is %s objects, expected 18 (run make clean)\n' "$$m" >&2; exit 1; }; \
	mkdir -p -- "$$sdk/lib/3do"; \
	cp -R -- build/output/System/. "$$sdk/takeme/System/"; \
	cp -f -- build/output/*.lib build/output/*.o "$$sdk/lib/3do/"; \
	printf 'installed %s System files and %s SDK objects into %s\n' "$$n" "$$m" "$$sdk"
clean:
	rm -rf -- build
help:
	printf '%s\n' 'Portfolio OS v3.0 [REBUILT]' \
	  'Source the intended 3do-devkit/activate-env, or write the devkit root' \
	  'to a .devkit-path file, before building.' \
	  'all (default): System overlay, 15 public libraries and three startup objects' \
	  'system / libs: build the selected product group' \
	  'check-tools: verify the SDK tools and the modbin/3dt capabilities required' \
	  'install: build, then copy the staged files into the sourced devkit' \
	  'clean: remove generated build/ only' \
	  'Removing or renaming an artifact needs make clean: make keeps stale outputs.' \
	  'bangon / certify / cdrom: optional developer programs (not installed)' \
	  'HOSTCC and SOURCE_DATE_EPOCH may be overridden.'

# Products are written directly. A failed recipe stops at its first failed line
# and make deletes the changed targets (.DELETE_ON_ERROR); recovering from any
# interrupted or inconsistent build is `make clean`. No SDK fallback and no
# linker duplicate suppression: conflicting live definitions are build errors.
define C_TEMPLATE
BUILD_TARGETS += $(1)
C_OBJECTS += $(1)
$(1): $(2) Makefile | $(dir $(1))
	$(ARMCC) $(filter-out -c,$(3)) -M -o "$(1)" "$(2)" > "$(1:.o=.d)"
	$(ARMCC) $(3) -o "$(1)" "$(2)"
endef

define ASM_TEMPLATE
BUILD_TARGETS += $(1)
$(1): $(2) Makefile $(4) $$(ASM_GENERATED) | $(dir $(1))
	$(ARMASM) $(3) -o "$(1)" "$(2)"
endef

define ARCHIVE_TEMPLATE
BUILD_TARGETS += $(1)
$(1): $(2) Makefile | $(dir $(1))
	$(ARMLIB) -c -o "$(1)" $(foreach member,$(2),"$(member)")
endef

define COPY_TEMPLATE
BUILD_TARGETS += $(1)
$(1): $(2) Makefile | $(dir $(1))
	cp -- "$(2)" "$(1)"
endef

# GNU make grouped targets repair a missing map/symbol listing by relinking.
# -symbols has its own explicit file; map output is captured with checked status.
# -remove drops unreferenced compiler runtime imports; -match 1 handles old APCS names.
define LINK_TEMPLATE
BUILD_TARGETS += $(1)
$(1) $(1:.aif=.map) $(1:.aif=.symbols) &: $(2) $(3) Makefile | $(dir $(1))
	$(ARMLINK) -match 0x1 -remove $(4) "$(1:.aif=.symbols)" -o "$(1)" $(foreach input,$(2) $(3),"$(input)") > "$(1:.aif=.map)" 2>&1 || { cat "$(1:.aif=.map)" >&2; exit 1; }
endef

# reset clears the historical timestamp/signature fields before the ZI stamp,
# so the final 3DO header values come from the per-artifact arguments below.
# No modbin --nodebug and no --strip-debug step: every image is linked with
# armlink -nodebug, so no debug data exists to strip (the strip step was a
# proven byte-level no-op) and reset preserves the required NOP debug-init policy.
# Images ship uncompressed: modbin --compress can emit an in-image decompressor
# whose parameters do not fit the payload it just wrote (jstring.folio decodes to
# garbage and dies at load), and compression buys only disc space.
#
# fixzi stamps aif_ZeroInitSize directly. The round trip through
# --compress/--decompress used to do this job: armlink writes the honest
# zero-init size (0 for images with no zero-init data), but the loader chain
# needs the field to also cover the file tail past the RW section (the
# self-relocation table and trailer are loaded DRAM-resident), and modbin
# stamps a synthetic tail-plus-slack value. fixzi computes it from the image
# itself instead: max(linked ZI, tail, 0x40 boot floor). See
# src/host/fixzi/fixzi.c.
define AIF_TEMPLATE
BUILD_TARGETS += $(1)
$(1): $(2) Makefile build/host/fixzi $(if $(4),build/host/romify) | $(dir $(1))
	$(MODBIN) --reset "$(2)" "$(1).reset"
	"build/host/fixzi" "$(1).reset" "$(1).zistamp"
	$(MODBIN) $(3) "$(1).zistamp" "$(1).aif"
	$(if $(4),"build/host/romify" < "$(1).aif" > "$(1)",cp -- "$(1).aif" "$(1)")
	rm -f "$(1).reset" "$(1).zistamp" "$(1).aif"
endef

define DIPIR_TEMPLATE
BUILD_TARGETS += $(1)
$(1): $(2) Makefile | $(dir $(1))
	test "`wc -c < "$(2)"`" -le 8128 || { printf '%s\n' 'cddipir unsigned image exceeds 8128 bytes' >&2; exit 1; }
	cp -- "$(2)" "$(1)"
endef

define CONTAINER_TEMPLATE
BUILD_TARGETS += $(1)
$(1): $(2) Makefile build/host/makeboot | $(dir $(1))
	"build/host/makeboot" $(3) -o "$(1)"
	$(TDT) sign-file --key-name 3do --replace --write "$(1)"
endef

# The ROM dipir checks boot_code with the 3DO key twice: once over the
# encrypted file and once more over the decrypted image.
define BOOT_TEMPLATE
BUILD_TARGETS += $(1)
$(1): $(2) Makefile | $(dir $(1))
	cp -- "$(2)" "$(1)"
	$(TDT) sign-file --key-name 3do --append --write "$(1)"
	$(TDT) encrypt-file "$(1)"
	$(TDT) sign-file --key-name 3do --append --write "$(1)"
endef

build/host/romify: src/host/romify/romify.c src/include/input/podrom.h Makefile | build/host/
	$(HOSTCC) -std=c99 -O2 -Wall -Wextra -o "$@" "src/host/romify/romify.c"

build/host/fixzi: src/host/fixzi/fixzi.c Makefile | build/host/
	$(HOSTCC) -std=c99 -O2 -Wall -Wextra -o "$@" "src/host/fixzi/fixzi.c"

build/host/makeboot: src/host/makeboot/makeboot.c Makefile | build/host/
	$(HOSTCC) -std=c99 -O2 -Wall -Wextra -o "$@" "src/host/makeboot/makeboot.c"

BUILD_TARGETS := build/host/romify build/host/fixzi build/host/makeboot
C_OBJECTS :=

ASM_GENERATED := build/obj/includes/macros.i build/obj/includes/registers.i build/obj/includes/operamath.i

# Shared assembly prerequisites; Video6 adds its font and macro inputs.
ASM_HEADERS := \
  src/include/libs/operamath/operamath.i \
  src/include/libs/operamath/macros.i \
  src/include/kernel/sherrie.i \
  src/include/kernel/registers.i \
  src/include/kernel/macros.i \
  src/include/kernel/timer.i \
  src/include/kernel/time.i \
  src/include/kernel/task.i \
  src/include/kernel/semaphore.i \
  src/include/kernel/nodes.i \
  src/include/kernel/msgport.i \
  src/include/kernel/mem.i \
  src/include/kernel/list.i \
  src/include/kernel/kernelnodes.i \
  src/include/kernel/kernelmacros.i \
  src/include/kernel/kernel.i \
  src/include/kernel/item.i \
  src/include/kernel/io.i \
  src/include/kernel/interrupts.i \
  src/include/kernel/folio.i \
  src/include/kernel/device.i \
  src/include/structs.i \
  src/include/inthard.i \
  src/include/hardware.i \
  src/include/graphics/stack.i \
  src/include/graphics/intgraf.i \
  src/include/graphics/graphics.i \
  src/include/dipir/stack.i \
  src/include/dipir/md5.i \
  src/include/debuggerfolio/folio/debuggerfolioequates.i

# Shared options preserve the historical command-line and include-search order.
BUILD_STAMP_DEFINES := '-DWHATSTRING="Portfolio OS v3.0 [REBUILT]"' '-DNOW="$(BUILD_DATE)"' '-DOPERAVERSION="Portfolio OS v3.0 [REBUILT]"'
ARM_C_SWST := -arch 3 -apcs 3/32bit/swstackcheck -bi -fa -za1 -wp -ff -zps0
ARM_C_NOSWST := -arch 3 -apcs 3/32bit/noswstackcheck -bi -fa -za1 -wp -ff -zps1 -Wa
PLATFORM_DEFINES := -DASIC_ANVIL -DCPU_ARM -DSYSTEM_CD
BOOT_DEFINES := -DBOOTABLECD -DRUNTIME -DPRODUCTION
RUNTIME_DEFINES := -DROMBUILD -DRUNTIME -DPRODUCTION
DEVELOPER_DEFINES := -DDEVELOPMENT
ARM_ASM_SWST := -bigend -Apcs 3/32bit/SWST
ARM_ASM_NOSWST := -bigend -Apcs 3/32bit
ASM_BOOT_DEFINES := -PD 'BOOTABLECD SETA 1' -PD 'DEVELOPMENT SETA 0' -PD 'ROMBUILD SETA 0'
ASM_DEVELOPER_DEFINES := -PD 'BOOTABLECD SETA 0' -PD 'DEVELOPMENT SETA 1' -PD 'ROMBUILD SETA 0'
ASM_RUNTIME_DEFINES := -PD 'BOOTABLECD SETA 0' -PD 'DEVELOPMENT SETA 0' -PD 'ROMBUILD SETA 1'

COMMON_INCLUDE_DIRS := \
  src/include \
  src/include/kernel \
  src/include/filesystem \
  src/include/graphics \
  src/include/input \
  src/include/audio/audiofolio \
  src/include/audio/musiclib \
  src/include/libs/operamath \
  src/include/libs/lib3DO \
  src/include/libs/c \
  src/include/compression/folio \
  src/include/international/folio \
  src/include/jstring/folio \
  src/include/debuggerfolio/folio

# Local headers take precedence; omit their duplicates from the common tail.
include-dirs = $(1) $(filter-out $(1),$(COMMON_INCLUDE_DIRS))

LIB_AUDIO_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/audio/musiclib src/include/audio/audiofolio src/include/audio/audiofolio))
LIB_CLIB_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/libs/c))
LIB_CLIB_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/libs/c build/obj/includes))
LIB_COMPRESSION_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/compression/lib src/include/compression/folio))
LIB_CPLUSLIB_C_INCLUDES := $(addprefix -J,$(call include-dirs,))
LIB_FILESYSTEM_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/filesystem/lib src/include/filesystem))
LIB_GRAPHICS_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/graphics))
LIB_GRAPHICS_ASM_INCLUDES := $(addprefix -I,$(call include-dirs, src/include/graphics build/obj/includes))
LIB_INPUT_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/input))
LIB_INTERNATIONAL_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/international/lib src/include/international/folio))
LIB_JSTRING_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/jstring/lib src/include/jstring/folio))
LIB_LIB3DO_ANIMUTILS_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/libs/lib3DO))
LIB_LIB3DO_CELUTILS_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/libs/lib3DO))
LIB_LIB3DO_DISPLAYUTILS_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/libs/lib3DO))
LIB_LIB3DO_IOUTILS_C_INCLUDES := $(addprefix -J,$(call include-dirs,))
LIB_LIB3DO_MISCUTILS_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/libs/lib3DO))
LIB_LIB3DO_TEXTLIB_ASM_INCLUDES := $(addprefix -I,$(call include-dirs, src/include/libs/lib3DO build/obj/includes))
LIB_LIB3DO_TEXTLIB_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/libs/lib3DO))
LIB_LIB3DO_TIMERUTILS_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/libs/lib3DO/TimerUtils src/include/libs/lib3DO))
LIB_MEMDEBUG_C_INCLUDES := $(addprefix -J,$(call include-dirs,))
LIB_MEMDEBUG_ASM_INCLUDES := $(addprefix -I,$(call include-dirs, build/obj/includes))
LIB_MUSIC_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/audio/musiclib src/include/audio/musiclib src/include/audio/audiofolio))
LIB_OBSOLETELIB3DO_C_INCLUDES := $(addprefix -J,$(call include-dirs,))
LIB_OPERAMATH_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/libs/operamath src/include/libs/operamath))
LIB_OPERAMATH_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/libs/operamath src/include/libs/operamath build/obj/includes))
LIB_SWI_ASM_INCLUDES := $(addprefix -I,$(call include-dirs, build/obj/includes))
LIB_KERNEL_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/libs/kernellib build/obj/includes))
LIB_KERNEL_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/libs/kernellib))
LIB_DEBUGGER_C_INCLUDES := $(addprefix -J,$(call include-dirs, src/include/debuggerfolio/folio))
RUNTIME_SHERRY_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/kernel src/include/kernel build/obj/includes))
RUNTIME_SHERRY_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/kernel src/include/kernel))
RUNTIME_OPERATOR_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/app/oper build/obj/includes))
RUNTIME_OPERATOR_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/app/oper))
RUNTIME_FS_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/filesystem src/include/filesystem build/obj/includes))
RUNTIME_FS_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/filesystem src/include/filesystem))
RUNTIME_MISC_ASM_INCLUDES := $(addprefix -I,$(call include-dirs, build/obj/includes))
RUNTIME_MISC_C_INCLUDES := $(addprefix -J,$(call include-dirs,))
RUNTIME_CDDIPIR_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/dipir build/obj/includes))
RUNTIME_CDDIPIR_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/dipir))
RUNTIME_AUDIO_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/audio/audiofolio src/include/audio/audiofolio src/include/audio/musiclib))
RUNTIME_GRAPHICS_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/graphics src/include/graphics src/include/libs/operamath))
RUNTIME_INTERNATIONAL_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/international/folio))
RUNTIME_JSTRING_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/jstring/folio))
RUNTIME_COMPRESSION_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/compression/folio))
RUNTIME_DEBUGGER_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/debuggerfolio/folio))
RUNTIME_DEBUGGER_ASM_INCLUDES := $(addprefix -I,$(call include-dirs,src/include/debuggerfolio/folio build/obj/includes))
SHELL_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/app/shell))
RUNTIME_EVENTBROKER_ASM_INCLUDES := $(addprefix -I,$(call include-dirs, src/include/input build/obj/includes))
LANGUAGE_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/international/drivers src/include/international/folio))
RUNTIME_NS_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/drivers/nsio))
RUNTIME_FMV_C_INCLUDES := $(addprefix -J,$(call include-dirs,src/include/drivers/fmv))
SYSTEM_PROGRAM_C_INCLUDES := $(addprefix -J,$(call include-dirs,))

# Subsystem profiles, with per-file ABI/optimization exceptions kept explicit.
LIB_AUDIO_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) -zo $(LIB_AUDIO_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_AUDIO_CFLAGS_BOOT := -Otime $(ARM_C_SWST) -zo $(LIB_AUDIO_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_AUDIO_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_AUDIO_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_AUDIO_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_AUDIO_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_CLIB_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_CLIB_ASFLAGS_COMMON := $(ARM_ASM_SWST) $(LIB_CLIB_ASM_INCLUDES)
LIB_CLIB_CFLAGS_COMMON := -Otime $(ARM_C_SWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_CLIB_CFLAGS_BOOT := -Otime $(ARM_C_SWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_CLIB_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_CLIB_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_CLIB_CFLAGS_STAMP_NOSWST := $(BUILD_STAMP_DEFINES) -Ospace $(ARM_C_NOSWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_CLIB_ASFLAGS_COMMON_NOSWST := $(ARM_ASM_NOSWST) $(LIB_CLIB_ASM_INCLUDES)
LIB_CLIB_CFLAGS_COMMON_NOSWST := -Ospace $(ARM_C_NOSWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_CLIB_CFLAGS_BOOT_NOSWST := -Ospace $(ARM_C_NOSWST) $(LIB_CLIB_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_COMPRESSION_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_COMPRESSION_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_COMPRESSION_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(LIB_COMPRESSION_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_COMPRESSION_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(LIB_COMPRESSION_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_CPLUSLIB_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_CPLUSLIB_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_CPLUSLIB_CFLAGS_COMMON := -Otime $(ARM_C_SWST) $(LIB_CPLUSLIB_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_FILESYSTEM_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_FILESYSTEM_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_FILESYSTEM_CFLAGS_BOOT := -Otime $(ARM_C_SWST) $(LIB_FILESYSTEM_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_FILESYSTEM_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(LIB_FILESYSTEM_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_FILESYSTEM_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(LIB_FILESYSTEM_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_GRAPHICS_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_GRAPHICS_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_GRAPHICS_CFLAGS_BOOT := -Otime $(ARM_C_SWST) $(LIB_GRAPHICS_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_GRAPHICS_ASFLAGS_BOOT := $(ARM_ASM_SWST) -NOW $(LIB_GRAPHICS_ASM_INCLUDES) $(ASM_BOOT_DEFINES)
LIB_GRAPHICS_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(LIB_GRAPHICS_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_GRAPHICS_ASFLAGS_DEVELOPER := $(ARM_ASM_SWST) -NOW $(LIB_GRAPHICS_ASM_INCLUDES) $(ASM_DEVELOPER_DEFINES)
LIB_GRAPHICS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(LIB_GRAPHICS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_GRAPHICS_ASFLAGS_RUNTIME := $(ARM_ASM_SWST) -NOW $(LIB_GRAPHICS_ASM_INCLUDES) $(ASM_RUNTIME_DEFINES)
LIB_INPUT_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -DCONTROLPORT -DARMC -fy -Otime $(ARM_C_SWST) $(LIB_INPUT_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_INPUT_CFLAGS_BOOT := -DCONTROLPORT -DARMC -fy -Otime $(ARM_C_SWST) $(LIB_INPUT_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_INPUT_CFLAGS_DEVELOPER := -DCONTROLPORT -DARMC -fy -Otime $(ARM_C_SWST) $(LIB_INPUT_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_INPUT_CFLAGS_RUNTIME := -ff -DCONTROLPORT -DARMC -fy -Otime $(ARM_C_SWST) $(LIB_INPUT_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_INTERNATIONAL_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -fy -Otime $(ARM_C_SWST) $(LIB_INTERNATIONAL_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_INTERNATIONAL_CFLAGS_DEVELOPER := -fy -Otime $(ARM_C_SWST) $(LIB_INTERNATIONAL_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_INTERNATIONAL_CFLAGS_RUNTIME := -fy -Otime $(ARM_C_SWST) $(LIB_INTERNATIONAL_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_JSTRING_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_JSTRING_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_JSTRING_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(LIB_JSTRING_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_JSTRING_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(LIB_JSTRING_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_LIB3DO_ANIMUTILS_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_ANIMUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_LIB3DO_CELUTILS_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_CELUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_LIB3DO_DISPLAYUTILS_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_DISPLAYUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_LIB3DO_IOUTILS_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_IOUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_LIB3DO_MISCUTILS_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_MISCUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_LIB3DO_TEXTLIB_ASFLAGS_DEVELOPER := $(ARM_ASM_SWST) -NOW $(LIB_LIB3DO_TEXTLIB_ASM_INCLUDES) $(ASM_DEVELOPER_DEFINES)
LIB_LIB3DO_TEXTLIB_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_TEXTLIB_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_LIB3DO_TIMERUTILS_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_TIMERUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_LIB3DO_ANIMUTILS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_ANIMUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_LIB3DO_CELUTILS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_CELUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_LIB3DO_DISPLAYUTILS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_DISPLAYUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_LIB3DO_IOUTILS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_IOUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_LIB3DO_MISCUTILS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_MISCUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_LIB3DO_TEXTLIB_ASFLAGS_RUNTIME := $(ARM_ASM_SWST) -NOW $(LIB_LIB3DO_TEXTLIB_ASM_INCLUDES) $(ASM_RUNTIME_DEFINES)
LIB_LIB3DO_TEXTLIB_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_TEXTLIB_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_LIB3DO_TIMERUTILS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_LIB3DO_TIMERUTILS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_MEMDEBUG_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_MEMDEBUG_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_MEMDEBUG_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(LIB_MEMDEBUG_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_MEMDEBUG_ASFLAGS_DEVELOPER := $(ARM_ASM_SWST) -NOW $(LIB_MEMDEBUG_ASM_INCLUDES) $(ASM_DEVELOPER_DEFINES)
LIB_MEMDEBUG_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(LIB_MEMDEBUG_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_MEMDEBUG_ASFLAGS_RUNTIME := $(ARM_ASM_SWST) -NOW $(LIB_MEMDEBUG_ASM_INCLUDES) $(ASM_RUNTIME_DEFINES)
LIB_MUSIC_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) -zo $(LIB_MUSIC_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_MUSIC_CFLAGS_BOOT := -Otime $(ARM_C_SWST) -zo $(LIB_MUSIC_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_MUSIC_CFLAGS_BOOT_USER := -DUSERONLY -Otime $(ARM_C_SWST) -zo $(LIB_MUSIC_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_MUSIC_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_MUSIC_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_MUSIC_CFLAGS_DEVELOPER_USER := -DUSERONLY -Otime $(ARM_C_SWST) -zo $(LIB_MUSIC_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_MUSIC_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_MUSIC_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_MUSIC_CFLAGS_RUNTIME_USER := -DUSERONLY -Otime $(ARM_C_SWST) -zo $(LIB_MUSIC_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_OBSOLETELIB3DO_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_OBSOLETELIB3DO_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_OBSOLETELIB3DO_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_OBSOLETELIB3DO_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_OPERAMATH_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(LIB_OPERAMATH_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_OPERAMATH_CFLAGS_BOOT := '-DMODE="runtime"' -Otime $(ARM_C_SWST) $(LIB_OPERAMATH_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_OPERAMATH_ASFLAGS_BOOT := $(ARM_ASM_SWST) $(LIB_OPERAMATH_ASM_INCLUDES) $(ASM_BOOT_DEFINES)
LIB_OPERAMATH_CFLAGS_DEVELOPER := '-DMODE="developer"' -Otime $(ARM_C_SWST) $(LIB_OPERAMATH_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_OPERAMATH_ASFLAGS_DEVELOPER := $(ARM_ASM_SWST) $(LIB_OPERAMATH_ASM_INCLUDES) $(ASM_DEVELOPER_DEFINES)
LIB_OPERAMATH_CFLAGS_RUNTIME := '-DMODE="runtime"' -Otime $(ARM_C_SWST) $(LIB_OPERAMATH_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_OPERAMATH_ASFLAGS_RUNTIME := $(ARM_ASM_SWST) $(LIB_OPERAMATH_ASM_INCLUDES) $(ASM_RUNTIME_DEFINES)
LIB_SWI_ASFLAGS_COMMON := $(ARM_ASM_NOSWST) $(LIB_SWI_ASM_INCLUDES)
LIB_KERNEL_ASFLAGS_BOOT := $(ARM_ASM_NOSWST) $(LIB_KERNEL_ASM_INCLUDES) $(ASM_BOOT_DEFINES)
LIB_KERNEL_CFLAGS_BOOT := -Otime $(ARM_C_SWST) $(LIB_KERNEL_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
LIB_KERNEL_ASFLAGS_DEVELOPER := $(ARM_ASM_NOSWST) $(LIB_KERNEL_ASM_INCLUDES) $(ASM_DEVELOPER_DEFINES)
LIB_KERNEL_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(LIB_KERNEL_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_KERNEL_ASFLAGS_RUNTIME := $(ARM_ASM_NOSWST) $(LIB_KERNEL_ASM_INCLUDES) $(ASM_RUNTIME_DEFINES)
LIB_KERNEL_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(LIB_KERNEL_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LIB_DEBUGGER_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) -zo $(LIB_DEBUGGER_C_INCLUDES) $(PLATFORM_DEFINES) -c
LIB_DEBUGGER_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) -zo $(LIB_DEBUGGER_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
LIB_DEBUGGER_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) -zo $(LIB_DEBUGGER_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_SHERRY_ASFLAGS_BOOT := $(ARM_ASM_SWST) -NOW $(RUNTIME_SHERRY_ASM_INCLUDES) -PD 'INT_MISC SETA 0' -PD 'EXT_MISC SETA 1' $(ASM_BOOT_DEFINES)
RUNTIME_SHERRY_CFLAGS_BOOT := -DKERNEL -DSUPER -DEXT_MISC -Otime $(ARM_C_SWST) $(RUNTIME_SHERRY_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
RUNTIME_SHERRY_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -DKERNEL -DSUPER -Otime $(ARM_C_SWST) $(RUNTIME_SHERRY_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_OPERATOR_ASFLAGS_COMMON := $(ARM_ASM_SWST) $(RUNTIME_OPERATOR_ASM_INCLUDES)
RUNTIME_OPERATOR_CFLAGS_RUNTIME := -DARMC -DROMBUILD -DPRODUCTION -Otime $(ARM_C_SWST) $(RUNTIME_OPERATOR_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_OPERATOR_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -DARMC -Otime $(ARM_C_SWST) $(RUNTIME_OPERATOR_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_FS_ASFLAGS_BOOT := $(ARM_ASM_SWST) $(RUNTIME_FS_ASM_INCLUDES) $(ASM_BOOT_DEFINES)
RUNTIME_FS_CFLAGS_BOOT := -DARMC -DDODAEMON -DSCANMOUNT -DAUTOMOUNT -DDOCACHE -Otime $(ARM_C_SWST) $(RUNTIME_FS_C_INCLUDES) $(PLATFORM_DEFINES) $(BOOT_DEFINES) -c
RUNTIME_FS_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -DARMC -DDODAEMON -DSCANMOUNT -Otime $(ARM_C_SWST) $(RUNTIME_FS_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_MISC_ASFLAGS_COMMON := $(ARM_ASM_SWST) -NOW $(RUNTIME_MISC_ASM_INCLUDES)
RUNTIME_MISC_CFLAGS_COMMON := -DKERNEL -DSUPER -Otime $(ARM_C_SWST) $(RUNTIME_MISC_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_CDDIPIR_ASFLAGS_COMMON := $(ARM_ASM_NOSWST) -NOW $(RUNTIME_CDDIPIR_ASM_INCLUDES)
RUNTIME_CDDIPIR_CFLAGS_COMMON_NOSWST := -DKERNEL -DSUPER -DENCRYPT -DROMBUILD -DMEICD_DRIVER -Ospace $(ARM_C_NOSWST) $(RUNTIME_CDDIPIR_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_CDDIPIR_CFLAGS_COMMON_NOSWST_APPSPLASH := -DKERNEL -DSUPER -DENCRYPT -DROMBUILD -DMEICD_DRIVER -Ospace $(ARM_C_NOSWST) $(RUNTIME_CDDIPIR_C_INCLUDES) $(PLATFORM_DEFINES) -DAPPSPLASH -c
RUNTIME_AUDIO_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(RUNTIME_AUDIO_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_AUDIO_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(RUNTIME_AUDIO_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_GRAPHICS_CFLAGS_RUNTIME := -DMODE=_MODE_runtime -Otime $(ARM_C_SWST) $(RUNTIME_GRAPHICS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_GRAPHICS_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(RUNTIME_GRAPHICS_C_INCLUDES) $(PLATFORM_DEFINES) -c
# -fy is load-bearing for the international ABI: the Locale struct is
# re-materialized from the verbatim 1995 CountryDatabase through
# PackedLocaleData's word-count table (ALLOC/INLINE(n) in 32-bit words), so
# the enums in Locale must be word-sized to match the serialized layout and
# the SDK binaries (pre-fix sizeof(Locale)=0x13c vs the SDK folio's 0x144,
# and every field after loc_Language landed at the wrong offset). The same
# applies to the .language drivers (DateComponents by value via
# GETDATESTRFUNC) and the client lib (intlLookupLocale exposes Locale).
RUNTIME_INTERNATIONAL_CFLAGS_RUNTIME := -DINTLFOLIO_PRIVATE -fy -Otime $(ARM_C_SWST) $(RUNTIME_INTERNATIONAL_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_INTERNATIONAL_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -DINTLFOLIO_PRIVATE -fy -Otime $(ARM_C_SWST) $(RUNTIME_INTERNATIONAL_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_JSTRING_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(RUNTIME_JSTRING_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_JSTRING_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(RUNTIME_JSTRING_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_COMPRESSION_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(RUNTIME_COMPRESSION_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_COMPRESSION_CFLAGS_RUNTIME_DEBUG := $(ARM_C_SWST) $(RUNTIME_COMPRESSION_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -g -c
RUNTIME_COMPRESSION_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(RUNTIME_COMPRESSION_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_DEBUGGER_CFLAGS_DEVELOPER := -Otime $(ARM_C_SWST) $(RUNTIME_DEBUGGER_C_INCLUDES) $(PLATFORM_DEFINES) $(DEVELOPER_DEFINES) -c
RUNTIME_DEBUGGER_ASFLAGS_DEVELOPER := $(ARM_ASM_SWST) -NOW $(RUNTIME_DEBUGGER_ASM_INCLUDES) $(ASM_DEVELOPER_DEFINES)
RUNTIME_DEBUGGER_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(RUNTIME_DEBUGGER_C_INCLUDES) $(PLATFORM_DEFINES) -c
SHELL_CFLAGS_RUNTIME := -DROMBUILD -DDEBUG=0 -DMODE=runtime -Ospace $(ARM_C_SWST) $(SHELL_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
SHELL_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Ospace $(ARM_C_SWST) $(SHELL_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_EVENTBROKER_ASFLAGS_RUNTIME := $(ARM_ASM_SWST) -NOW $(RUNTIME_EVENTBROKER_ASM_INCLUDES) $(ASM_RUNTIME_DEFINES)
RUNTIME_EVENTBROKER_CFLAGS_RUNTIME := -DCONTROLPORT -DARMC -ff -Otime $(ARM_C_SWST) $(LIB_INPUT_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -fy -c
CPORT_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -DCONTROLPORT -DARMC -Otime $(ARM_C_SWST) $(LIB_INPUT_C_INCLUDES) $(PLATFORM_DEFINES) -fy -c
CPORT_ASFLAGS_COMMON := $(ARM_ASM_SWST) -NOW $(RUNTIME_EVENTBROKER_ASM_INCLUDES)
CPORT_CFLAGS_COMMON := -DCONTROLPORT -DARMC -Otime $(ARM_C_SWST) $(LIB_INPUT_C_INCLUDES) $(PLATFORM_DEFINES) -fy -c
LANGUAGE_CFLAGS_RUNTIME := -fy -Otime $(ARM_C_SWST) $(LANGUAGE_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
LANGUAGE_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -fy -Otime $(ARM_C_SWST) $(LANGUAGE_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_NS_CFLAGS_RUNTIME := -Otime $(ARM_C_SWST) $(RUNTIME_NS_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_NS_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -Otime $(ARM_C_SWST) $(RUNTIME_NS_C_INCLUDES) $(PLATFORM_DEFINES) -c
RUNTIME_FMV_CFLAGS_RUNTIME := -DMIABUILD=0 -DCLOSEDCAPTION=0 -Otime $(ARM_C_SWST) $(RUNTIME_FMV_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -c
RUNTIME_FMV_CFLAGS_RUNTIME_DEBUG := -DMIABUILD=0 -DCLOSEDCAPTION=0 $(ARM_C_SWST) $(RUNTIME_FMV_C_INCLUDES) $(PLATFORM_DEFINES) $(RUNTIME_DEFINES) -g -c
RUNTIME_FMV_CFLAGS_STAMP := $(BUILD_STAMP_DEFINES) -DMIABUILD=0 -DCLOSEDCAPTION=0 -Otime $(ARM_C_SWST) $(RUNTIME_FMV_C_INCLUDES) $(PLATFORM_DEFINES) -c
FS_PROGRAM_CFLAGS_COMMON := -DARMC -DDODAEMON -DSCANMOUNT -Otime $(ARM_C_SWST) $(RUNTIME_FS_C_INCLUDES) $(PLATFORM_DEFINES) -c
SYSTEM_PROGRAM_CFLAGS_COMMON := -Otime $(ARM_C_SWST) $(SYSTEM_PROGRAM_C_INCLUDES) $(PLATFORM_DEFINES) -c


# Component directories contain production sources only. Lists below preserve
# historical member order; newly added local sources join the normal variants.
component-sources = $(wildcard src/$(1)/*.c src/$(1)/*.s src/$(1)/*/*.c src/$(1)/*/*.s)
# Only genuinely different library/startup builds need a variant directory.
object-dir = build/obj/$(1)/$(if $(filter libs/% startup,$(1)),$(if $(filter-out neutral,$(2)),$(2)/))
object = $(call object-dir,$(1),$(2))$(notdir $(3)).o
objects = $(addprefix $(call object-dir,$(1),$(2)),$(addsuffix .o,$(notdir $(3))))

define COMPONENT_TEMPLATE
$(foreach source,$($(1)_SOURCES),$(eval $(call $(if $(filter %.c,$(source)),C_TEMPLATE,ASM_TEMPLATE),$(call object,$(2),$(3),$(source)),$(source),$(or $($(1)_$(notdir $(source))_FLAGS),$($(1)_$(if $(filter %.c,$(source)),CFLAGS,ASFLAGS))),$(or $($(1)_$(notdir $(source))_HEADERS),$(ASM_HEADERS)))))
endef

# libs/audio
libs_audio_NEW_SOURCES = $(filter-out src/libs/audio/audio_lib.c src/libs/audio/builddate.c,$(call component-sources,libs/audio))
libs_audio_neutral_INPUTS := \
  src/libs/audio/builddate.c
libs_audio_neutral_SOURCES = $(libs_audio_neutral_INPUTS)
libs_audio_neutral_CFLAGS := $(LIB_AUDIO_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_audio_neutral,libs/audio,neutral))

libs_audio_boot_INPUTS := \
  src/libs/audio/audio_lib.c
libs_audio_boot_SOURCES = $(libs_audio_boot_INPUTS) $(libs_audio_NEW_SOURCES)
libs_audio_boot_CFLAGS := $(LIB_AUDIO_CFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,libs_audio_boot,libs/audio,boot))

libs_audio_developer_SOURCES = $(libs_audio_boot_INPUTS) $(libs_audio_NEW_SOURCES)
libs_audio_developer_CFLAGS := $(LIB_AUDIO_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_audio_developer,libs/audio,developer))

libs_audio_runtime_SOURCES = $(libs_audio_boot_INPUTS) $(libs_audio_NEW_SOURCES)
libs_audio_runtime_CFLAGS := $(LIB_AUDIO_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_audio_runtime,libs/audio,runtime))

# libs/clib
libs_clib_NEW_SOURCES = $(filter-out src/libs/clib/CountBits.c src/libs/clib/FindLSB.s src/libs/clib/FindMSB.s src/libs/clib/addtimes.c src/libs/clib/allocvectors.s src/libs/clib/atoi.c src/libs/clib/autosize.c src/libs/clib/availMem.c src/libs/clib/bcopy.c src/libs/clib/bsearch.c src/libs/clib/builddate.c src/libs/clib/bzero.c src/libs/clib/calloc.c src/libs/clib/cfree.c src/libs/clib/changebits.s src/libs/clib/chval.c src/libs/clib/comparetimes.c src/libs/clib/createBufferedMsg.c src/libs/clib/createDev.c src/libs/clib/createDrvr.c src/libs/clib/createFIRQ.c src/libs/clib/createIOReq.c src/libs/clib/createMsg.c src/libs/clib/createMsgPort.c src/libs/clib/createSema4.c src/libs/clib/createSizedMsg.c src/libs/clib/createSmallMsg.c src/libs/clib/createThread.c src/libs/clib/createUniqueMsgPort.c src/libs/clib/createUniqueSema4.c src/libs/clib/createitemva.c src/libs/clib/createsizeditemva.c src/libs/clib/createtimerio.c src/libs/clib/ctype.c src/libs/clib/deletetimerio.c src/libs/clib/doio.c src/libs/clib/dov.c src/libs/clib/dumpnode.c src/libs/clib/dumptaglist.c src/libs/clib/errno.c src/libs/clib/fastfill.s src/libs/clib/fclose.c src/libs/clib/fgetc.c src/libs/clib/filbuf.c src/libs/clib/findandopenitem.c src/libs/clib/findandopenitemva.c src/libs/clib/finditem.c src/libs/clib/finditemva.c src/libs/clib/findnodefromhead.c src/libs/clib/findnodefromtail.c src/libs/clib/findversioneditem.c src/libs/clib/fopen.c src/libs/clib/fputs.c src/libs/clib/fread.c src/libs/clib/free.c src/libs/clib/fseek.c src/libs/clib/ftell.c src/libs/clib/fwrite.c src/libs/clib/getnodecount.c src/libs/clib/getnodeposfromhead.c src/libs/clib/getnodeposfromtail.c src/libs/clib/getpsr.s src/libs/clib/gettagarg.c src/libs/clib/insertnodeafter.c src/libs/clib/insertnodebefore.c src/libs/clib/isuser.c src/libs/clib/kbvectors.s src/libs/clib/malloc.c src/libs/clib/memchr.c src/libs/clib/memcmp.c src/libs/clib/memmove.c src/libs/clib/nofpdisplay.c src/libs/clib/noop.c src/libs/clib/panic.c src/libs/clib/perror.c src/libs/clib/printf.c src/libs/clib/prterr.c src/libs/clib/qsort.c src/libs/clib/rand.c src/libs/clib/rangerand.s src/libs/clib/readMsg.c src/libs/clib/realloc.c src/libs/clib/remove.c src/libs/clib/samplesystemtimetv.s src/libs/clib/scanf.c src/libs/clib/sdiv.s src/libs/clib/sdiv10.s src/libs/clib/sdivtest.s src/libs/clib/setjmp.s src/libs/clib/sprintf.c src/libs/clib/stdlib.c src/libs/clib/strcasecmp.c src/libs/clib/strcat.c src/libs/clib/strchr.c src/libs/clib/strcmp.c src/libs/clib/strcpy.c src/libs/clib/strcspn.c src/libs/clib/strerror.c src/libs/clib/strlen.c src/libs/clib/strncasecmp.c src/libs/clib/strncat.c src/libs/clib/strncmp.c src/libs/clib/strncpy.c src/libs/clib/strpbrk.c src/libs/clib/strrchr.c src/libs/clib/strspn.c src/libs/clib/strstr.c src/libs/clib/strtok.c src/libs/clib/strtol.c src/libs/clib/strtoul.c src/libs/clib/subtimes.c src/libs/clib/swap.s src/libs/clib/syserr.c src/libs/clib/system.c src/libs/clib/tmpfile.c src/libs/clib/typeofmem.c src/libs/clib/udiv.s src/libs/clib/udiv10.s src/libs/clib/ungetc.c src/libs/clib/vector1.c src/libs/clib/vector10.c src/libs/clib/vector13.c src/libs/clib/vector14.c src/libs/clib/vector17.c src/libs/clib/vector19.c src/libs/clib/vector2.c src/libs/clib/vector20.c src/libs/clib/vector21.c src/libs/clib/vector22.c src/libs/clib/vector3.c src/libs/clib/vector38.c src/libs/clib/vector39.c src/libs/clib/vector4.c src/libs/clib/vector44.c src/libs/clib/vector45.c src/libs/clib/vector5.c src/libs/clib/vector6.c src/libs/clib/vector9.c src/libs/clib/version.c src/libs/clib/vprintf.c src/libs/clib/vsprintf.c src/libs/clib/w64copy.s src/libs/clib/w64zero.s src/libs/clib/waittime.c src/libs/clib/waituntil.c,$(call component-sources,libs/clib))
libs_clib_neutral_INPUTS := \
  src/libs/clib/builddate.c \
  src/libs/clib/addtimes.c \
  src/libs/clib/atoi.c \
  src/libs/clib/autosize.c \
  src/libs/clib/availMem.c \
  src/libs/clib/bcopy.c \
  src/libs/clib/bsearch.c \
  src/libs/clib/bzero.c \
  src/libs/clib/calloc.c \
  src/libs/clib/cfree.c \
  src/libs/clib/chval.c \
  src/libs/clib/comparetimes.c \
  src/libs/clib/CountBits.c \
  src/libs/clib/createBufferedMsg.c \
  src/libs/clib/createDev.c \
  src/libs/clib/createDrvr.c \
  src/libs/clib/createFIRQ.c \
  src/libs/clib/createIOReq.c \
  src/libs/clib/createitemva.c \
  src/libs/clib/createMsg.c \
  src/libs/clib/createMsgPort.c \
  src/libs/clib/createSema4.c \
  src/libs/clib/createsizeditemva.c \
  src/libs/clib/createSizedMsg.c \
  src/libs/clib/createSmallMsg.c \
  src/libs/clib/createThread.c \
  src/libs/clib/createtimerio.c \
  src/libs/clib/createUniqueMsgPort.c \
  src/libs/clib/createUniqueSema4.c \
  src/libs/clib/ctype.c \
  src/libs/clib/deletetimerio.c \
  src/libs/clib/doio.c \
  src/libs/clib/dov.c \
  src/libs/clib/dumpnode.c \
  src/libs/clib/dumptaglist.c \
  src/libs/clib/errno.c \
  src/libs/clib/fclose.c \
  src/libs/clib/fgetc.c \
  src/libs/clib/filbuf.c \
  src/libs/clib/findandopenitem.c \
  src/libs/clib/findandopenitemva.c \
  src/libs/clib/finditem.c \
  src/libs/clib/finditemva.c \
  src/libs/clib/findnodefromhead.c \
  src/libs/clib/findnodefromtail.c \
  src/libs/clib/findversioneditem.c \
  src/libs/clib/fopen.c \
  src/libs/clib/fputs.c \
  src/libs/clib/fread.c \
  src/libs/clib/free.c \
  src/libs/clib/fseek.c \
  src/libs/clib/ftell.c \
  src/libs/clib/fwrite.c \
  src/libs/clib/getnodecount.c \
  src/libs/clib/getnodeposfromhead.c \
  src/libs/clib/getnodeposfromtail.c \
  src/libs/clib/gettagarg.c \
  src/libs/clib/insertnodeafter.c \
  src/libs/clib/insertnodebefore.c \
  src/libs/clib/isuser.c \
  src/libs/clib/malloc.c \
  src/libs/clib/memchr.c \
  src/libs/clib/memcmp.c \
  src/libs/clib/memmove.c \
  src/libs/clib/nofpdisplay.c \
  src/libs/clib/noop.c \
  src/libs/clib/panic.c \
  src/libs/clib/perror.c \
  src/libs/clib/printf.c \
  src/libs/clib/qsort.c \
  src/libs/clib/rand.c \
  src/libs/clib/readMsg.c \
  src/libs/clib/realloc.c \
  src/libs/clib/remove.c \
  src/libs/clib/scanf.c \
  src/libs/clib/sprintf.c \
  src/libs/clib/stdlib.c \
  src/libs/clib/strcasecmp.c \
  src/libs/clib/strcat.c \
  src/libs/clib/strchr.c \
  src/libs/clib/strcmp.c \
  src/libs/clib/strcpy.c \
  src/libs/clib/strcspn.c \
  src/libs/clib/strerror.c \
  src/libs/clib/strlen.c \
  src/libs/clib/strncasecmp.c \
  src/libs/clib/strncat.c \
  src/libs/clib/strncmp.c \
  src/libs/clib/strncpy.c \
  src/libs/clib/strpbrk.c \
  src/libs/clib/strrchr.c \
  src/libs/clib/strspn.c \
  src/libs/clib/strstr.c \
  src/libs/clib/strtok.c \
  src/libs/clib/strtol.c \
  src/libs/clib/strtoul.c \
  src/libs/clib/subtimes.c \
  src/libs/clib/syserr.c \
  src/libs/clib/system.c \
  src/libs/clib/tmpfile.c \
  src/libs/clib/typeofmem.c \
  src/libs/clib/ungetc.c \
  src/libs/clib/vector10.c \
  src/libs/clib/vector13.c \
  src/libs/clib/vector14.c \
  src/libs/clib/vector17.c \
  src/libs/clib/vector19.c \
  src/libs/clib/vector1.c \
  src/libs/clib/vector20.c \
  src/libs/clib/vector21.c \
  src/libs/clib/vector22.c \
  src/libs/clib/vector2.c \
  src/libs/clib/vector38.c \
  src/libs/clib/vector39.c \
  src/libs/clib/vector3.c \
  src/libs/clib/vector44.c \
  src/libs/clib/vector45.c \
  src/libs/clib/vector4.c \
  src/libs/clib/vector5.c \
  src/libs/clib/vector6.c \
  src/libs/clib/vector9.c \
  src/libs/clib/version.c \
  src/libs/clib/vprintf.c \
  src/libs/clib/vsprintf.c \
  src/libs/clib/waittime.c \
  src/libs/clib/waituntil.c \
  src/libs/clib/allocvectors.s \
  src/libs/clib/FindMSB.s \
  src/libs/clib/FindLSB.s \
  src/libs/clib/changebits.s \
  src/libs/clib/getpsr.s \
  src/libs/clib/kbvectors.s \
  src/libs/clib/rangerand.s \
  src/libs/clib/samplesystemtimetv.s \
  src/libs/clib/sdiv.s \
  src/libs/clib/sdiv10.s \
  src/libs/clib/sdivtest.s \
  src/libs/clib/setjmp.s \
  src/libs/clib/swap.s \
  src/libs/clib/udiv.s \
  src/libs/clib/udiv10.s \
  src/libs/clib/fastfill.s \
  src/libs/clib/w64copy.s \
  src/libs/clib/w64zero.s
libs_clib_neutral_SOURCES = $(libs_clib_neutral_INPUTS)
libs_clib_neutral_CFLAGS := $(LIB_CLIB_CFLAGS_COMMON)
libs_clib_neutral_ASFLAGS := $(LIB_CLIB_ASFLAGS_COMMON)
libs_clib_neutral_builddate.c_FLAGS := $(LIB_CLIB_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_clib_neutral,libs/clib,neutral))

libs_clib_boot_INPUTS := \
  src/libs/clib/prterr.c
libs_clib_boot_SOURCES = $(libs_clib_boot_INPUTS) $(libs_clib_NEW_SOURCES)
libs_clib_boot_CFLAGS := $(LIB_CLIB_CFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,libs_clib_boot,libs/clib,boot))

libs_clib_developer_SOURCES = $(libs_clib_boot_INPUTS) $(libs_clib_NEW_SOURCES)
libs_clib_developer_CFLAGS := $(LIB_CLIB_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_clib_developer,libs/clib,developer))

libs_clib_runtime_SOURCES = $(libs_clib_boot_INPUTS) $(libs_clib_NEW_SOURCES)
libs_clib_runtime_CFLAGS := $(LIB_CLIB_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_clib_runtime,libs/clib,runtime))

libs_clib_dipir_neutral_SOURCES = $(libs_clib_neutral_INPUTS)
libs_clib_dipir_neutral_CFLAGS := $(LIB_CLIB_CFLAGS_COMMON_NOSWST)
libs_clib_dipir_neutral_ASFLAGS := $(LIB_CLIB_ASFLAGS_COMMON_NOSWST)
libs_clib_dipir_neutral_builddate.c_FLAGS := $(LIB_CLIB_CFLAGS_STAMP_NOSWST)
$(eval $(call COMPONENT_TEMPLATE,libs_clib_dipir_neutral,libs/clib,dipir-neutral))

libs_clib_dipir_boot_SOURCES = $(libs_clib_boot_INPUTS) $(libs_clib_NEW_SOURCES)
libs_clib_dipir_boot_CFLAGS := $(LIB_CLIB_CFLAGS_BOOT_NOSWST)
$(eval $(call COMPONENT_TEMPLATE,libs_clib_dipir_boot,libs/clib,dipir-boot))

# libs/compression
libs_compression_NEW_SOURCES = $(filter-out src/libs/compression/builddate.c src/libs/compression/closefolio.c src/libs/compression/compress.c src/libs/compression/createcompressor.c src/libs/compression/createcompressorva.c src/libs/compression/createdecompressor.c src/libs/compression/createdecompressorva.c src/libs/compression/decompress.c src/libs/compression/deletecompressor.c src/libs/compression/deletedecompressor.c src/libs/compression/feedcompressor.c src/libs/compression/feeddecompressor.c src/libs/compression/getcompressorworkbuffersize.c src/libs/compression/getcompressorworkbuffersizeva.c src/libs/compression/getdecompressorworkbuffersize.c src/libs/compression/getdecompressorworkbuffersizeva.c src/libs/compression/openfolio.c,$(call component-sources,libs/compression))
libs_compression_neutral_INPUTS := \
  src/libs/compression/builddate.c
libs_compression_neutral_SOURCES = $(libs_compression_neutral_INPUTS)
libs_compression_neutral_CFLAGS := $(LIB_COMPRESSION_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_compression_neutral,libs/compression,neutral))

libs_compression_developer_INPUTS := \
  src/libs/compression/closefolio.c \
  src/libs/compression/createcompressor.c \
  src/libs/compression/createdecompressor.c \
  src/libs/compression/deletecompressor.c \
  src/libs/compression/deletedecompressor.c \
  src/libs/compression/feedcompressor.c \
  src/libs/compression/feeddecompressor.c \
  src/libs/compression/getcompressorworkbuffersize.c \
  src/libs/compression/getdecompressorworkbuffersize.c \
  src/libs/compression/openfolio.c \
  src/libs/compression/compress.c \
  src/libs/compression/decompress.c \
  src/libs/compression/createcompressorva.c \
  src/libs/compression/createdecompressorva.c \
  src/libs/compression/getcompressorworkbuffersizeva.c \
  src/libs/compression/getdecompressorworkbuffersizeva.c
libs_compression_developer_SOURCES = $(libs_compression_developer_INPUTS) $(libs_compression_NEW_SOURCES)
libs_compression_developer_CFLAGS := $(LIB_COMPRESSION_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_compression_developer,libs/compression,developer))

libs_compression_runtime_SOURCES = $(libs_compression_developer_INPUTS) $(libs_compression_NEW_SOURCES)
libs_compression_runtime_CFLAGS := $(LIB_COMPRESSION_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_compression_runtime,libs/compression,runtime))

# libs/cpluslib
libs_cpluslib_NEW_SOURCES = $(filter-out src/libs/cpluslib/builddate.c src/libs/cpluslib/cplusruntime.c,$(call component-sources,libs/cpluslib))
libs_cpluslib_neutral_INPUTS := \
  src/libs/cpluslib/builddate.c \
  src/libs/cpluslib/cplusruntime.c
libs_cpluslib_neutral_SOURCES = $(libs_cpluslib_neutral_INPUTS) $(libs_cpluslib_NEW_SOURCES)
libs_cpluslib_neutral_CFLAGS := $(LIB_CPLUSLIB_CFLAGS_STAMP)
libs_cpluslib_neutral_cplusruntime.c_FLAGS := $(LIB_CPLUSLIB_CFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,libs_cpluslib_neutral,libs/cpluslib,neutral))

# libs/filesystem
libs_filesystem_NEW_SOURCES = $(filter-out src/libs/filesystem/builddate.c src/libs/filesystem/closedirectory.c src/libs/filesystem/closediskstream.c src/libs/filesystem/closefolio.c src/libs/filesystem/executeassubroutine.c src/libs/filesystem/executeasthread.c src/libs/filesystem/getfilefolio.c src/libs/filesystem/initfilefolioglue.c src/libs/filesystem/loadcode.c src/libs/filesystem/loadprogram.c src/libs/filesystem/loadprogramprio.c src/libs/filesystem/opendirectoryitem.c src/libs/filesystem/opendirectorypath.c src/libs/filesystem/opendiskstream.c src/libs/filesystem/openfolio.c src/libs/filesystem/readdirectory.c src/libs/filesystem/readdiskstream.c src/libs/filesystem/seekdiskstream.c src/libs/filesystem/unloadcode.c,$(call component-sources,libs/filesystem))
libs_filesystem_neutral_INPUTS := \
  src/libs/filesystem/builddate.c
libs_filesystem_neutral_SOURCES = $(libs_filesystem_neutral_INPUTS)
libs_filesystem_neutral_CFLAGS := $(LIB_FILESYSTEM_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_filesystem_neutral,libs/filesystem,neutral))

libs_filesystem_boot_INPUTS := \
  src/libs/filesystem/closedirectory.c \
  src/libs/filesystem/closediskstream.c \
  src/libs/filesystem/closefolio.c \
  src/libs/filesystem/executeassubroutine.c \
  src/libs/filesystem/executeasthread.c \
  src/libs/filesystem/getfilefolio.c \
  src/libs/filesystem/initfilefolioglue.c \
  src/libs/filesystem/loadcode.c \
  src/libs/filesystem/loadprogram.c \
  src/libs/filesystem/loadprogramprio.c \
  src/libs/filesystem/opendirectoryitem.c \
  src/libs/filesystem/opendirectorypath.c \
  src/libs/filesystem/opendiskstream.c \
  src/libs/filesystem/openfolio.c \
  src/libs/filesystem/readdirectory.c \
  src/libs/filesystem/readdiskstream.c \
  src/libs/filesystem/seekdiskstream.c \
  src/libs/filesystem/unloadcode.c
libs_filesystem_boot_SOURCES = $(libs_filesystem_boot_INPUTS) $(libs_filesystem_NEW_SOURCES)
libs_filesystem_boot_CFLAGS := $(LIB_FILESYSTEM_CFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,libs_filesystem_boot,libs/filesystem,boot))

libs_filesystem_developer_SOURCES = $(libs_filesystem_boot_INPUTS) $(libs_filesystem_NEW_SOURCES)
libs_filesystem_developer_CFLAGS := $(LIB_FILESYSTEM_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_filesystem_developer,libs/filesystem,developer))

libs_filesystem_runtime_SOURCES = $(libs_filesystem_boot_INPUTS) $(libs_filesystem_NEW_SOURCES)
libs_filesystem_runtime_CFLAGS := $(LIB_FILESYSTEM_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_filesystem_runtime,libs/filesystem,runtime))

# libs/graphics
libs_graphics_NEW_SOURCES = $(filter-out src/libs/graphics/addscreengroup.c src/libs/graphics/builddate.c src/libs/graphics/clonevram.c src/libs/graphics/clonevramdefer.c src/libs/graphics/closefolio.c src/libs/graphics/copyvram.c src/libs/graphics/copyvramdefer.c src/libs/graphics/createbitmapva.c src/libs/graphics/createscreengroup.c src/libs/graphics/createvdlva.c src/libs/graphics/deletescreengroup.c src/libs/graphics/disablehavg.c src/libs/graphics/disablevavg.c src/libs/graphics/displayoverlay.c src/libs/graphics/displayscreen.c src/libs/graphics/drawcels.c src/libs/graphics/drawchar.c src/libs/graphics/drawscreencels.c src/libs/graphics/drawtext16.c src/libs/graphics/drawtext8.c src/libs/graphics/drawto.c src/libs/graphics/enablehavg.c src/libs/graphics/enablevavg.c src/libs/graphics/fastmapcel.s src/libs/graphics/fillrect.c src/libs/graphics/getcurrentfont.c src/libs/graphics/getfirstdisplayinfo.c src/libs/graphics/getpixeladdress.c src/libs/graphics/getvblattrs.c src/libs/graphics/getvblioreq.c src/libs/graphics/getvramioreq.c src/libs/graphics/mapcel.c src/libs/graphics/modifyvdl.c src/libs/graphics/moveto.c src/libs/graphics/openfolio.c src/libs/graphics/querygraphics.c src/libs/graphics/querygraphicslist.c src/libs/graphics/readclutcolor.c src/libs/graphics/readpixel.c src/libs/graphics/removescreengroup.c src/libs/graphics/resetcurrentfont.c src/libs/graphics/resetreadaddress.c src/libs/graphics/resetscreencolors.c src/libs/graphics/setbgpen.c src/libs/graphics/setcecontrol.c src/libs/graphics/setcewatchdog.c src/libs/graphics/setclipheight.c src/libs/graphics/setcliporigin.c src/libs/graphics/setclipwidth.c src/libs/graphics/setcurrentfontccb.c src/libs/graphics/setfgpen.c src/libs/graphics/setreadaddress.c src/libs/graphics/setscreencolor.c src/libs/graphics/setscreencolors.c src/libs/graphics/setvblattrs.c src/libs/graphics/setvdl.c src/libs/graphics/setvram.c src/libs/graphics/setvramdefer.c src/libs/graphics/submitvdl.c src/libs/graphics/supergrafdo.s src/libs/graphics/supervectors.s src/libs/graphics/waitvbl.c src/libs/graphics/waitvbldefer.c src/libs/graphics/writepixel.c,$(call component-sources,libs/graphics))
libs_graphics_neutral_INPUTS := \
  src/libs/graphics/builddate.c
libs_graphics_neutral_SOURCES = $(libs_graphics_neutral_INPUTS)
libs_graphics_neutral_CFLAGS := $(LIB_GRAPHICS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_graphics_neutral,libs/graphics,neutral))

libs_graphics_boot_INPUTS := \
  src/libs/graphics/addscreengroup.c \
  src/libs/graphics/clonevram.c \
  src/libs/graphics/clonevramdefer.c \
  src/libs/graphics/closefolio.c \
  src/libs/graphics/copyvram.c \
  src/libs/graphics/copyvramdefer.c \
  src/libs/graphics/createscreengroup.c \
  src/libs/graphics/createbitmapva.c \
  src/libs/graphics/createvdlva.c \
  src/libs/graphics/deletescreengroup.c \
  src/libs/graphics/disablehavg.c \
  src/libs/graphics/disablevavg.c \
  src/libs/graphics/displayoverlay.c \
  src/libs/graphics/displayscreen.c \
  src/libs/graphics/drawcels.c \
  src/libs/graphics/drawchar.c \
  src/libs/graphics/drawscreencels.c \
  src/libs/graphics/drawtext16.c \
  src/libs/graphics/drawtext8.c \
  src/libs/graphics/drawto.c \
  src/libs/graphics/enablehavg.c \
  src/libs/graphics/enablevavg.c \
  src/libs/graphics/fillrect.c \
  src/libs/graphics/getcurrentfont.c \
  src/libs/graphics/getfirstdisplayinfo.c \
  src/libs/graphics/getpixeladdress.c \
  src/libs/graphics/getvblattrs.c \
  src/libs/graphics/getvblioreq.c \
  src/libs/graphics/getvramioreq.c \
  src/libs/graphics/mapcel.c \
  src/libs/graphics/modifyvdl.c \
  src/libs/graphics/moveto.c \
  src/libs/graphics/openfolio.c \
  src/libs/graphics/querygraphics.c \
  src/libs/graphics/querygraphicslist.c \
  src/libs/graphics/readclutcolor.c \
  src/libs/graphics/readpixel.c \
  src/libs/graphics/removescreengroup.c \
  src/libs/graphics/resetcurrentfont.c \
  src/libs/graphics/resetreadaddress.c \
  src/libs/graphics/resetscreencolors.c \
  src/libs/graphics/setbgpen.c \
  src/libs/graphics/setcecontrol.c \
  src/libs/graphics/setcewatchdog.c \
  src/libs/graphics/setclipheight.c \
  src/libs/graphics/setcliporigin.c \
  src/libs/graphics/setclipwidth.c \
  src/libs/graphics/setcurrentfontccb.c \
  src/libs/graphics/setfgpen.c \
  src/libs/graphics/setreadaddress.c \
  src/libs/graphics/setscreencolor.c \
  src/libs/graphics/setscreencolors.c \
  src/libs/graphics/setvblattrs.c \
  src/libs/graphics/setvdl.c \
  src/libs/graphics/setvram.c \
  src/libs/graphics/setvramdefer.c \
  src/libs/graphics/submitvdl.c \
  src/libs/graphics/waitvbl.c \
  src/libs/graphics/waitvbldefer.c \
  src/libs/graphics/writepixel.c \
  src/libs/graphics/fastmapcel.s \
  src/libs/graphics/supergrafdo.s \
  src/libs/graphics/supervectors.s
libs_graphics_boot_SOURCES = $(libs_graphics_boot_INPUTS) $(libs_graphics_NEW_SOURCES)
libs_graphics_boot_CFLAGS := $(LIB_GRAPHICS_CFLAGS_BOOT)
libs_graphics_boot_ASFLAGS := $(LIB_GRAPHICS_ASFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,libs_graphics_boot,libs/graphics,boot))

libs_graphics_developer_SOURCES = $(libs_graphics_boot_INPUTS) $(libs_graphics_NEW_SOURCES)
libs_graphics_developer_CFLAGS := $(LIB_GRAPHICS_CFLAGS_DEVELOPER)
libs_graphics_developer_ASFLAGS := $(LIB_GRAPHICS_ASFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_graphics_developer,libs/graphics,developer))

libs_graphics_runtime_SOURCES = $(libs_graphics_boot_INPUTS) $(libs_graphics_NEW_SOURCES)
libs_graphics_runtime_CFLAGS := $(LIB_GRAPHICS_CFLAGS_RUNTIME)
libs_graphics_runtime_ASFLAGS := $(LIB_GRAPHICS_ASFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_graphics_runtime,libs/graphics,runtime))

# libs/input
libs_input_NEW_SOURCES = $(filter-out src/libs/input/EventUtility.c src/libs/input/libbuilddate.c,$(call component-sources,libs/input))
libs_input_neutral_INPUTS := \
  src/libs/input/libbuilddate.c
libs_input_neutral_SOURCES = $(libs_input_neutral_INPUTS)
libs_input_neutral_CFLAGS := $(LIB_INPUT_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_input_neutral,libs/input,neutral))

libs_input_boot_INPUTS := \
  src/libs/input/EventUtility.c
libs_input_boot_SOURCES = $(libs_input_boot_INPUTS) $(libs_input_NEW_SOURCES)
libs_input_boot_CFLAGS := $(LIB_INPUT_CFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,libs_input_boot,libs/input,boot))

libs_input_developer_SOURCES = $(libs_input_boot_INPUTS) $(libs_input_NEW_SOURCES)
libs_input_developer_CFLAGS := $(LIB_INPUT_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_input_developer,libs/input,developer))

libs_input_runtime_SOURCES = $(libs_input_boot_INPUTS) $(libs_input_NEW_SOURCES)
libs_input_runtime_CFLAGS := $(LIB_INPUT_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_input_runtime,libs/input,runtime))

# libs/international
libs_international_NEW_SOURCES = $(filter-out src/libs/international/builddate.c src/libs/international/closefolio.c src/libs/international/comparestrings.c src/libs/international/convertstring.c src/libs/international/formatdate.c src/libs/international/formatnumber.c src/libs/international/getcharattrs.c src/libs/international/openfolio.c src/libs/international/transliteratestring.c,$(call component-sources,libs/international))
libs_international_neutral_INPUTS := \
  src/libs/international/builddate.c
libs_international_neutral_SOURCES = $(libs_international_neutral_INPUTS)
libs_international_neutral_CFLAGS := $(LIB_INTERNATIONAL_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_international_neutral,libs/international,neutral))

libs_international_developer_INPUTS := \
  src/libs/international/closefolio.c \
  src/libs/international/comparestrings.c \
  src/libs/international/convertstring.c \
  src/libs/international/formatdate.c \
  src/libs/international/formatnumber.c \
  src/libs/international/getcharattrs.c \
  src/libs/international/openfolio.c \
  src/libs/international/transliteratestring.c
libs_international_developer_SOURCES = $(libs_international_developer_INPUTS) $(libs_international_NEW_SOURCES)
libs_international_developer_CFLAGS := $(LIB_INTERNATIONAL_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_international_developer,libs/international,developer))

libs_international_runtime_SOURCES = $(libs_international_developer_INPUTS) $(libs_international_NEW_SOURCES)
libs_international_runtime_CFLAGS := $(LIB_INTERNATIONAL_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_international_runtime,libs/international,runtime))

# libs/jstring
libs_jstring_NEW_SOURCES = $(filter-out src/libs/jstring/builddate.c src/libs/jstring/closefolio.c src/libs/jstring/convertascii2shiftjis.c src/libs/jstring/convertfullkana2halfkana.c src/libs/jstring/convertfullkana2hiragana.c src/libs/jstring/convertfullkana2romaji.c src/libs/jstring/converthalfkana2fullkana.c src/libs/jstring/converthalfkana2hiragana.c src/libs/jstring/converthalfkana2romaji.c src/libs/jstring/converthiragana2fullkana.c src/libs/jstring/converthiragana2halfkana.c src/libs/jstring/converthiragana2romaji.c src/libs/jstring/convertromaji2fullkana.c src/libs/jstring/convertromaji2halfkana.c src/libs/jstring/convertromaji2hiragana.c src/libs/jstring/convertshiftjis2ascii.c src/libs/jstring/convertshiftjis2unicode.c src/libs/jstring/convertunicode2shiftjis.c src/libs/jstring/openfolio.c,$(call component-sources,libs/jstring))
libs_jstring_neutral_INPUTS := \
  src/libs/jstring/builddate.c
libs_jstring_neutral_SOURCES = $(libs_jstring_neutral_INPUTS)
libs_jstring_neutral_CFLAGS := $(LIB_JSTRING_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_jstring_neutral,libs/jstring,neutral))

libs_jstring_developer_INPUTS := \
  src/libs/jstring/closefolio.c \
  src/libs/jstring/convertshiftjis2unicode.c \
  src/libs/jstring/convertascii2shiftjis.c \
  src/libs/jstring/convertfullkana2halfkana.c \
  src/libs/jstring/convertfullkana2hiragana.c \
  src/libs/jstring/convertfullkana2romaji.c \
  src/libs/jstring/converthalfkana2fullkana.c \
  src/libs/jstring/converthalfkana2hiragana.c \
  src/libs/jstring/converthalfkana2romaji.c \
  src/libs/jstring/converthiragana2fullkana.c \
  src/libs/jstring/converthiragana2halfkana.c \
  src/libs/jstring/converthiragana2romaji.c \
  src/libs/jstring/convertromaji2fullkana.c \
  src/libs/jstring/convertromaji2halfkana.c \
  src/libs/jstring/convertromaji2hiragana.c \
  src/libs/jstring/convertshiftjis2ascii.c \
  src/libs/jstring/convertunicode2shiftjis.c \
  src/libs/jstring/openfolio.c
libs_jstring_developer_SOURCES = $(libs_jstring_developer_INPUTS) $(libs_jstring_NEW_SOURCES)
libs_jstring_developer_CFLAGS := $(LIB_JSTRING_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_jstring_developer,libs/jstring,developer))

libs_jstring_runtime_SOURCES = $(libs_jstring_developer_INPUTS) $(libs_jstring_NEW_SOURCES)
libs_jstring_runtime_CFLAGS := $(LIB_JSTRING_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_jstring_runtime,libs/jstring,runtime))

# libs/lib3do/AnimUtils
libs_lib3do_AnimUtils_NEW_SOURCES = $(filter-out src/libs/lib3do/AnimUtils/DrawAnimCel.c src/libs/lib3do/AnimUtils/GetAnimCel.c src/libs/lib3do/AnimUtils/LoadAnim.c src/libs/lib3do/AnimUtils/ParseAnim.c,$(call component-sources,libs/lib3do/AnimUtils))
libs_lib3do_AnimUtils_developer_INPUTS := \
  src/libs/lib3do/AnimUtils/DrawAnimCel.c \
  src/libs/lib3do/AnimUtils/GetAnimCel.c \
  src/libs/lib3do/AnimUtils/LoadAnim.c \
  src/libs/lib3do/AnimUtils/ParseAnim.c
libs_lib3do_AnimUtils_developer_SOURCES = $(libs_lib3do_AnimUtils_developer_INPUTS) $(libs_lib3do_AnimUtils_NEW_SOURCES)
libs_lib3do_AnimUtils_developer_CFLAGS := $(LIB_LIB3DO_ANIMUTILS_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_AnimUtils_developer,libs/lib3do/AnimUtils,developer))

libs_lib3do_AnimUtils_runtime_SOURCES = $(libs_lib3do_AnimUtils_developer_INPUTS) $(libs_lib3do_AnimUtils_NEW_SOURCES)
libs_lib3do_AnimUtils_runtime_CFLAGS := $(LIB_LIB3DO_ANIMUTILS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_AnimUtils_runtime,libs/lib3do/AnimUtils,runtime))

# libs/lib3do/CelUtils
libs_lib3do_CelUtils_NEW_SOURCES = $(filter-out src/libs/lib3do/CelUtils/CenterPoint.c src/libs/lib3do/CelUtils/CenterRect.c src/libs/lib3do/CelUtils/CenterRectCelFPoint.c src/libs/lib3do/CelUtils/CenterRectCelIPoint.c src/libs/lib3do/CelUtils/CenterRectCelRect.c src/libs/lib3do/CelUtils/ChainCels.c src/libs/lib3do/CelUtils/CloneCel.c src/libs/lib3do/CelUtils/CreateBackdropCel.c src/libs/lib3do/CelUtils/CreateCel.c src/libs/lib3do/CelUtils/CreateLRFormCel.c src/libs/lib3do/CelUtils/CreateSubrectCel.c src/libs/lib3do/CelUtils/CrossFadeCels.c src/libs/lib3do/CelUtils/DeleteCelMagic.c src/libs/lib3do/CelUtils/GetCelBufferSize.c src/libs/lib3do/CelUtils/InitCel.c src/libs/lib3do/CelUtils/InterUnionRect.c src/libs/lib3do/CelUtils/LinkCel.c src/libs/lib3do/CelUtils/LoadCel.c src/libs/lib3do/CelUtils/MapCelToPoint.c src/libs/lib3do/CelUtils/MapCelToQuad.c src/libs/lib3do/CelUtils/MapCelToRect.c src/libs/lib3do/CelUtils/OffsetCel.c src/libs/lib3do/CelUtils/OffsetInsetRect.c src/libs/lib3do/CelUtils/ParseCel.c src/libs/lib3do/CelUtils/PointConversions.c src/libs/lib3do/CelUtils/RectConversions.c src/libs/lib3do/CelUtils/RectFromCel.c src/libs/lib3do/CelUtils/RenderCelPixel.c,$(call component-sources,libs/lib3do/CelUtils))
libs_lib3do_CelUtils_developer_INPUTS := \
  src/libs/lib3do/CelUtils/CenterPoint.c \
  src/libs/lib3do/CelUtils/CenterRect.c \
  src/libs/lib3do/CelUtils/CenterRectCelFPoint.c \
  src/libs/lib3do/CelUtils/CenterRectCelIPoint.c \
  src/libs/lib3do/CelUtils/CenterRectCelRect.c \
  src/libs/lib3do/CelUtils/ChainCels.c \
  src/libs/lib3do/CelUtils/CloneCel.c \
  src/libs/lib3do/CelUtils/CreateBackdropCel.c \
  src/libs/lib3do/CelUtils/CreateCel.c \
  src/libs/lib3do/CelUtils/CreateLRFormCel.c \
  src/libs/lib3do/CelUtils/CreateSubrectCel.c \
  src/libs/lib3do/CelUtils/CrossFadeCels.c \
  src/libs/lib3do/CelUtils/DeleteCelMagic.c \
  src/libs/lib3do/CelUtils/GetCelBufferSize.c \
  src/libs/lib3do/CelUtils/InitCel.c \
  src/libs/lib3do/CelUtils/InterUnionRect.c \
  src/libs/lib3do/CelUtils/LinkCel.c \
  src/libs/lib3do/CelUtils/LoadCel.c \
  src/libs/lib3do/CelUtils/MapCelToPoint.c \
  src/libs/lib3do/CelUtils/MapCelToQuad.c \
  src/libs/lib3do/CelUtils/MapCelToRect.c \
  src/libs/lib3do/CelUtils/OffsetCel.c \
  src/libs/lib3do/CelUtils/OffsetInsetRect.c \
  src/libs/lib3do/CelUtils/ParseCel.c \
  src/libs/lib3do/CelUtils/PointConversions.c \
  src/libs/lib3do/CelUtils/RectConversions.c \
  src/libs/lib3do/CelUtils/RectFromCel.c \
  src/libs/lib3do/CelUtils/RenderCelPixel.c
libs_lib3do_CelUtils_developer_SOURCES = $(libs_lib3do_CelUtils_developer_INPUTS) $(libs_lib3do_CelUtils_NEW_SOURCES)
libs_lib3do_CelUtils_developer_CFLAGS := $(LIB_LIB3DO_CELUTILS_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_CelUtils_developer,libs/lib3do/CelUtils,developer))

libs_lib3do_CelUtils_runtime_SOURCES = $(libs_lib3do_CelUtils_developer_INPUTS) $(libs_lib3do_CelUtils_NEW_SOURCES)
libs_lib3do_CelUtils_runtime_CFLAGS := $(LIB_LIB3DO_CELUTILS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_CelUtils_runtime,libs/lib3do/CelUtils,runtime))

# libs/lib3do/DisplayUtils
libs_lib3do_DisplayUtils_NEW_SOURCES = $(filter-out src/libs/lib3do/DisplayUtils/ClearBitmap.c src/libs/lib3do/DisplayUtils/CreateBasicDisplay.c src/libs/lib3do/DisplayUtils/DrawImage.c src/libs/lib3do/DisplayUtils/FadeFromBlack.c src/libs/lib3do/DisplayUtils/FadeToBlack.c src/libs/lib3do/DisplayUtils/LoadImage.c,$(call component-sources,libs/lib3do/DisplayUtils))
libs_lib3do_DisplayUtils_developer_INPUTS := \
  src/libs/lib3do/DisplayUtils/ClearBitmap.c \
  src/libs/lib3do/DisplayUtils/CreateBasicDisplay.c \
  src/libs/lib3do/DisplayUtils/DrawImage.c \
  src/libs/lib3do/DisplayUtils/FadeFromBlack.c \
  src/libs/lib3do/DisplayUtils/FadeToBlack.c \
  src/libs/lib3do/DisplayUtils/LoadImage.c
libs_lib3do_DisplayUtils_developer_SOURCES = $(libs_lib3do_DisplayUtils_developer_INPUTS) $(libs_lib3do_DisplayUtils_NEW_SOURCES)
libs_lib3do_DisplayUtils_developer_CFLAGS := $(LIB_LIB3DO_DISPLAYUTILS_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_DisplayUtils_developer,libs/lib3do/DisplayUtils,developer))

libs_lib3do_DisplayUtils_runtime_SOURCES = $(libs_lib3do_DisplayUtils_developer_INPUTS) $(libs_lib3do_DisplayUtils_NEW_SOURCES)
libs_lib3do_DisplayUtils_runtime_CFLAGS := $(LIB_LIB3DO_DISPLAYUTILS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_DisplayUtils_runtime,libs/lib3do/DisplayUtils,runtime))

# libs/lib3do/IOUtils
libs_lib3do_IOUtils_NEW_SOURCES = $(filter-out src/libs/lib3do/IOUtils/AsyncLoadFile.c src/libs/lib3do/IOUtils/BlockFile.c src/libs/lib3do/IOUtils/GetFileSize.c src/libs/lib3do/IOUtils/LoadFile.c src/libs/lib3do/IOUtils/ReadFile.c src/libs/lib3do/IOUtils/SaveFile.c src/libs/lib3do/IOUtils/WriteMacFile.c,$(call component-sources,libs/lib3do/IOUtils))
libs_lib3do_IOUtils_developer_INPUTS := \
  src/libs/lib3do/IOUtils/AsyncLoadFile.c \
  src/libs/lib3do/IOUtils/BlockFile.c \
  src/libs/lib3do/IOUtils/GetFileSize.c \
  src/libs/lib3do/IOUtils/LoadFile.c \
  src/libs/lib3do/IOUtils/ReadFile.c \
  src/libs/lib3do/IOUtils/SaveFile.c \
  src/libs/lib3do/IOUtils/WriteMacFile.c
libs_lib3do_IOUtils_developer_SOURCES = $(libs_lib3do_IOUtils_developer_INPUTS) $(libs_lib3do_IOUtils_NEW_SOURCES)
libs_lib3do_IOUtils_developer_CFLAGS := $(LIB_LIB3DO_IOUTILS_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_IOUtils_developer,libs/lib3do/IOUtils,developer))

libs_lib3do_IOUtils_runtime_SOURCES = $(libs_lib3do_IOUtils_developer_INPUTS) $(libs_lib3do_IOUtils_NEW_SOURCES)
libs_lib3do_IOUtils_runtime_CFLAGS := $(LIB_LIB3DO_IOUTILS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_IOUtils_runtime,libs/lib3do/IOUtils,runtime))

# libs/lib3do/MiscUtils
libs_lib3do_MiscUtils_NEW_SOURCES = $(filter-out src/libs/lib3do/MiscUtils/Debug3DO.c src/libs/lib3do/MiscUtils/GetChunk.c src/libs/lib3do/MiscUtils/MSEvents.c src/libs/lib3do/MiscUtils/UMemory.c,$(call component-sources,libs/lib3do/MiscUtils))
libs_lib3do_MiscUtils_developer_INPUTS := \
  src/libs/lib3do/MiscUtils/Debug3DO.c \
  src/libs/lib3do/MiscUtils/GetChunk.c \
  src/libs/lib3do/MiscUtils/MSEvents.c \
  src/libs/lib3do/MiscUtils/UMemory.c
libs_lib3do_MiscUtils_developer_SOURCES = $(libs_lib3do_MiscUtils_developer_INPUTS) $(libs_lib3do_MiscUtils_NEW_SOURCES)
libs_lib3do_MiscUtils_developer_CFLAGS := $(LIB_LIB3DO_MISCUTILS_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_MiscUtils_developer,libs/lib3do/MiscUtils,developer))

libs_lib3do_MiscUtils_runtime_SOURCES = $(libs_lib3do_MiscUtils_developer_INPUTS) $(libs_lib3do_MiscUtils_NEW_SOURCES)
libs_lib3do_MiscUtils_runtime_CFLAGS := $(LIB_LIB3DO_MISCUTILS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_MiscUtils_runtime,libs/lib3do/MiscUtils,runtime))

# libs/lib3do/TextLib
libs_lib3do_TextLib_NEW_SOURCES = $(filter-out src/libs/lib3do/TextLib/FontBlit3To8_.s src/libs/lib3do/TextLib/FontBlit5To8_.s src/libs/lib3do/TextLib/FontLib.c src/libs/lib3do/TextLib/TextLib.c src/libs/lib3do/TextLib/taTextLib.c,$(call component-sources,libs/lib3do/TextLib))
libs_lib3do_TextLib_developer_INPUTS := \
  src/libs/lib3do/TextLib/FontLib.c \
  src/libs/lib3do/TextLib/TextLib.c \
  src/libs/lib3do/TextLib/taTextLib.c \
  src/libs/lib3do/TextLib/FontBlit3To8_.s \
  src/libs/lib3do/TextLib/FontBlit5To8_.s
libs_lib3do_TextLib_developer_SOURCES = $(libs_lib3do_TextLib_developer_INPUTS) $(libs_lib3do_TextLib_NEW_SOURCES)
libs_lib3do_TextLib_developer_CFLAGS := $(LIB_LIB3DO_TEXTLIB_CFLAGS_DEVELOPER)
libs_lib3do_TextLib_developer_ASFLAGS := $(LIB_LIB3DO_TEXTLIB_ASFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_TextLib_developer,libs/lib3do/TextLib,developer))

libs_lib3do_TextLib_runtime_SOURCES = $(libs_lib3do_TextLib_developer_INPUTS) $(libs_lib3do_TextLib_NEW_SOURCES)
libs_lib3do_TextLib_runtime_CFLAGS := $(LIB_LIB3DO_TEXTLIB_CFLAGS_RUNTIME)
libs_lib3do_TextLib_runtime_ASFLAGS := $(LIB_LIB3DO_TEXTLIB_ASFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_TextLib_runtime,libs/lib3do/TextLib,runtime))

# libs/lib3do/TimerUtils
libs_lib3do_TimerUtils_NEW_SOURCES = $(filter-out src/libs/lib3do/TimerUtils/TimerServicesAPI.c src/libs/lib3do/TimerUtils/TimerServicesAPIU.c src/libs/lib3do/TimerUtils/TimerServicesAPIV.c src/libs/lib3do/TimerUtils/TimerServicesThread.c src/libs/lib3do/TimerUtils/TimerUtilsGetIOReq.c src/libs/lib3do/TimerUtils/TimerUtilsGetTime.c src/libs/lib3do/TimerUtils/TimerUtilsSleep.c,$(call component-sources,libs/lib3do/TimerUtils))
libs_lib3do_TimerUtils_developer_INPUTS := \
  src/libs/lib3do/TimerUtils/TimerServicesAPI.c \
  src/libs/lib3do/TimerUtils/TimerServicesAPIU.c \
  src/libs/lib3do/TimerUtils/TimerServicesAPIV.c \
  src/libs/lib3do/TimerUtils/TimerServicesThread.c \
  src/libs/lib3do/TimerUtils/TimerUtilsGetIOReq.c \
  src/libs/lib3do/TimerUtils/TimerUtilsGetTime.c \
  src/libs/lib3do/TimerUtils/TimerUtilsSleep.c
libs_lib3do_TimerUtils_developer_SOURCES = $(libs_lib3do_TimerUtils_developer_INPUTS) $(libs_lib3do_TimerUtils_NEW_SOURCES)
libs_lib3do_TimerUtils_developer_CFLAGS := $(LIB_LIB3DO_TIMERUTILS_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_TimerUtils_developer,libs/lib3do/TimerUtils,developer))

libs_lib3do_TimerUtils_runtime_SOURCES = $(libs_lib3do_TimerUtils_developer_INPUTS) $(libs_lib3do_TimerUtils_NEW_SOURCES)
libs_lib3do_TimerUtils_runtime_CFLAGS := $(LIB_LIB3DO_TIMERUTILS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_lib3do_TimerUtils_runtime,libs/lib3do/TimerUtils,runtime))

# libs/memdebug
libs_memdebug_NEW_SOURCES = $(filter-out src/libs/memdebug/allocvectors.s src/libs/memdebug/autodocs.c src/libs/memdebug/builddate.c src/libs/memdebug/createthread.c src/libs/memdebug/errors.c src/libs/memdebug/memdebug.c,$(call component-sources,libs/memdebug))
libs_memdebug_neutral_INPUTS := \
  src/libs/memdebug/builddate.c
libs_memdebug_neutral_SOURCES = $(libs_memdebug_neutral_INPUTS)
libs_memdebug_neutral_CFLAGS := $(LIB_MEMDEBUG_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_memdebug_neutral,libs/memdebug,neutral))

libs_memdebug_developer_INPUTS := \
  src/libs/memdebug/memdebug.c \
  src/libs/memdebug/createthread.c \
  src/libs/memdebug/errors.c \
  src/libs/memdebug/autodocs.c \
  src/libs/memdebug/allocvectors.s
libs_memdebug_developer_SOURCES = $(libs_memdebug_developer_INPUTS) $(libs_memdebug_NEW_SOURCES)
libs_memdebug_developer_CFLAGS := $(LIB_MEMDEBUG_CFLAGS_DEVELOPER)
libs_memdebug_developer_ASFLAGS := $(LIB_MEMDEBUG_ASFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_memdebug_developer,libs/memdebug,developer))

libs_memdebug_runtime_SOURCES = $(libs_memdebug_developer_INPUTS) $(libs_memdebug_NEW_SOURCES)
libs_memdebug_runtime_CFLAGS := $(LIB_MEMDEBUG_CFLAGS_RUNTIME)
libs_memdebug_runtime_ASFLAGS := $(LIB_MEMDEBUG_ASFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_memdebug_runtime,libs/memdebug,runtime))

# libs/music
libs_music_NEW_SOURCES = $(filter-out src/libs/music/builddate.c src/libs/music/errors.c src/libs/music/flex_stream.c src/libs/music/handy_tools.c src/libs/music/iff_fs_tools.c src/libs/music/juggler.c src/libs/music/midifile.c src/libs/music/score.c src/libs/music/score_mfloader.c src/libs/music/score_pimaploader.c src/libs/music/selectsampleplayer.c src/libs/music/sound3d.c src/libs/music/soundfile.c src/libs/music/soundplayer.c src/libs/music/soundplayer_file.c src/libs/music/soundplayer_sample.c src/libs/music/soundspooler.c,$(call component-sources,libs/music))
libs_music_neutral_INPUTS := \
  src/libs/music/builddate.c
libs_music_neutral_SOURCES = $(libs_music_neutral_INPUTS)
libs_music_neutral_CFLAGS := $(LIB_MUSIC_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_music_neutral,libs/music,neutral))

libs_music_boot_INPUTS := \
  src/libs/music/juggler.c \
  src/libs/music/score_mfloader.c \
  src/libs/music/score_pimaploader.c \
  src/libs/music/score.c \
  src/libs/music/midifile.c \
  src/libs/music/selectsampleplayer.c \
  src/libs/music/soundplayer.c \
  src/libs/music/soundplayer_file.c \
  src/libs/music/soundplayer_sample.c \
  src/libs/music/soundfile.c \
  src/libs/music/soundspooler.c \
  src/libs/music/sound3d.c \
  src/libs/music/iff_fs_tools.c \
  src/libs/music/flex_stream.c \
  src/libs/music/errors.c \
  src/libs/music/handy_tools.c
libs_music_boot_SOURCES = $(libs_music_boot_INPUTS) $(libs_music_NEW_SOURCES)
libs_music_boot_CFLAGS := $(LIB_MUSIC_CFLAGS_BOOT)
libs_music_boot_handy_tools.c_FLAGS := $(LIB_MUSIC_CFLAGS_BOOT_USER)
$(eval $(call COMPONENT_TEMPLATE,libs_music_boot,libs/music,boot))

libs_music_developer_SOURCES = $(libs_music_boot_INPUTS) $(libs_music_NEW_SOURCES)
libs_music_developer_CFLAGS := $(LIB_MUSIC_CFLAGS_DEVELOPER)
libs_music_developer_handy_tools.c_FLAGS := $(LIB_MUSIC_CFLAGS_DEVELOPER_USER)
$(eval $(call COMPONENT_TEMPLATE,libs_music_developer,libs/music,developer))

libs_music_runtime_SOURCES = $(libs_music_boot_INPUTS) $(libs_music_NEW_SOURCES)
libs_music_runtime_CFLAGS := $(LIB_MUSIC_CFLAGS_RUNTIME)
libs_music_runtime_handy_tools.c_FLAGS := $(LIB_MUSIC_CFLAGS_RUNTIME_USER)
$(eval $(call COMPONENT_TEMPLATE,libs_music_runtime,libs/music,runtime))

# libs/obsoletelib3do
libs_obsoletelib3do_NEW_SOURCES = $(filter-out src/libs/obsoletelib3do/CenterCelOnScreen.c src/libs/obsoletelib3do/CenterRectf16.c src/libs/obsoletelib3do/ChangeInitialDir.c src/libs/obsoletelib3do/FadeInCel.c src/libs/obsoletelib3do/FadeOutCel.c src/libs/obsoletelib3do/FrameBufferToCel.c src/libs/obsoletelib3do/FreeBuffer.c src/libs/obsoletelib3do/LoadSoundEffect.c src/libs/obsoletelib3do/LoadSoundFX.c src/libs/obsoletelib3do/MakeNewCel.c src/libs/obsoletelib3do/MakeNewDupCCB.c src/libs/obsoletelib3do/MapP2Cel.c src/libs/obsoletelib3do/MoveCel.c src/libs/obsoletelib3do/OpenAudio.c src/libs/obsoletelib3do/OpenMacLink.c src/libs/obsoletelib3do/OpenSPORT.c src/libs/obsoletelib3do/PreMoveCel.c src/libs/obsoletelib3do/ReadControlPad.c src/libs/obsoletelib3do/SetCelScale.c src/libs/obsoletelib3do/SetChannel.c src/libs/obsoletelib3do/SetFadeInCel.c src/libs/obsoletelib3do/SetFadeOutCel.c src/libs/obsoletelib3do/SetMixer.c src/libs/obsoletelib3do/SetMixerChannel.c src/libs/obsoletelib3do/SetQuad.c src/libs/obsoletelib3do/SetRectf16.c src/libs/obsoletelib3do/ShutDown.c src/libs/obsoletelib3do/autodocs.c,$(call component-sources,libs/obsoletelib3do))
libs_obsoletelib3do_developer_INPUTS := \
  src/libs/obsoletelib3do/autodocs.c \
  src/libs/obsoletelib3do/CenterCelOnScreen.c \
  src/libs/obsoletelib3do/CenterRectf16.c \
  src/libs/obsoletelib3do/ChangeInitialDir.c \
  src/libs/obsoletelib3do/FadeInCel.c \
  src/libs/obsoletelib3do/FadeOutCel.c \
  src/libs/obsoletelib3do/FrameBufferToCel.c \
  src/libs/obsoletelib3do/FreeBuffer.c \
  src/libs/obsoletelib3do/LoadSoundEffect.c \
  src/libs/obsoletelib3do/LoadSoundFX.c \
  src/libs/obsoletelib3do/MakeNewCel.c \
  src/libs/obsoletelib3do/MakeNewDupCCB.c \
  src/libs/obsoletelib3do/MapP2Cel.c \
  src/libs/obsoletelib3do/MoveCel.c \
  src/libs/obsoletelib3do/OpenAudio.c \
  src/libs/obsoletelib3do/OpenMacLink.c \
  src/libs/obsoletelib3do/OpenSPORT.c \
  src/libs/obsoletelib3do/PreMoveCel.c \
  src/libs/obsoletelib3do/ReadControlPad.c \
  src/libs/obsoletelib3do/SetCelScale.c \
  src/libs/obsoletelib3do/SetChannel.c \
  src/libs/obsoletelib3do/SetFadeInCel.c \
  src/libs/obsoletelib3do/SetFadeOutCel.c \
  src/libs/obsoletelib3do/SetMixer.c \
  src/libs/obsoletelib3do/SetMixerChannel.c \
  src/libs/obsoletelib3do/SetQuad.c \
  src/libs/obsoletelib3do/SetRectf16.c \
  src/libs/obsoletelib3do/ShutDown.c
libs_obsoletelib3do_developer_SOURCES = $(libs_obsoletelib3do_developer_INPUTS) $(libs_obsoletelib3do_NEW_SOURCES)
libs_obsoletelib3do_developer_CFLAGS := $(LIB_OBSOLETELIB3DO_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_obsoletelib3do_developer,libs/obsoletelib3do,developer))

libs_obsoletelib3do_runtime_SOURCES = $(libs_obsoletelib3do_developer_INPUTS) $(libs_obsoletelib3do_NEW_SOURCES)
libs_obsoletelib3do_runtime_CFLAGS := $(LIB_OBSOLETELIB3DO_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_obsoletelib3do_runtime,libs/obsoletelib3do,runtime))

# libs/operamath
libs_operamath_NEW_SOURCES = $(filter-out src/libs/operamath/add64.s src/libs/operamath/atan2f16.c src/libs/operamath/bigsintable.c src/libs/operamath/cmps64.s src/libs/operamath/cmpu64.s src/libs/operamath/divs32.s src/libs/operamath/divu32.s src/libs/operamath/divu64.s src/libs/operamath/libbuilddate.c src/libs/operamath/mul64.s src/libs/operamath/mulsf30.s src/libs/operamath/mulu32_64.s src/libs/operamath/neg64.s src/libs/operamath/not64.s src/libs/operamath/operamath.c src/libs/operamath/sinf16.s src/libs/operamath/sinf30.s src/libs/operamath/sinf32.c src/libs/operamath/softmath.s src/libs/operamath/sqrt32.s src/libs/operamath/sqrt64_32.s src/libs/operamath/square64.s src/libs/operamath/squaresf16.s src/libs/operamath/squareuf16.s src/libs/operamath/sub64.s,$(call component-sources,libs/operamath))
libs_operamath_neutral_INPUTS := \
  src/libs/operamath/libbuilddate.c
libs_operamath_neutral_SOURCES = $(libs_operamath_neutral_INPUTS)
libs_operamath_neutral_CFLAGS := $(LIB_OPERAMATH_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_operamath_neutral,libs/operamath,neutral))

libs_operamath_boot_INPUTS := \
  src/libs/operamath/atan2f16.c \
  src/libs/operamath/bigsintable.c \
  src/libs/operamath/operamath.c \
  src/libs/operamath/sinf32.c \
  src/libs/operamath/add64.s \
  src/libs/operamath/cmps64.s \
  src/libs/operamath/cmpu64.s \
  src/libs/operamath/divs32.s \
  src/common/operamath/divs64.s \
  src/libs/operamath/divu32.s \
  src/libs/operamath/divu64.s \
  src/libs/operamath/mul64.s \
  src/common/operamath/muls32_64.s \
  src/libs/operamath/mulsf30.s \
  src/libs/operamath/mulu32_64.s \
  src/libs/operamath/neg64.s \
  src/libs/operamath/not64.s \
  src/libs/operamath/sinf16.s \
  src/libs/operamath/sinf30.s \
  src/libs/operamath/softmath.s \
  src/libs/operamath/sqrt32.s \
  src/libs/operamath/sqrt64_32.s \
  src/common/operamath/sqrtf16.s \
  src/libs/operamath/square64.s \
  src/libs/operamath/squaresf16.s \
  src/libs/operamath/squareuf16.s \
  src/libs/operamath/sub64.s
libs_operamath_boot_SOURCES = $(libs_operamath_boot_INPUTS) $(libs_operamath_NEW_SOURCES)
libs_operamath_boot_CFLAGS := $(LIB_OPERAMATH_CFLAGS_BOOT)
libs_operamath_boot_ASFLAGS := $(LIB_OPERAMATH_ASFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,libs_operamath_boot,libs/operamath,boot))

libs_operamath_developer_SOURCES = $(libs_operamath_boot_INPUTS) $(libs_operamath_NEW_SOURCES)
libs_operamath_developer_CFLAGS := $(LIB_OPERAMATH_CFLAGS_DEVELOPER)
libs_operamath_developer_ASFLAGS := $(LIB_OPERAMATH_ASFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_operamath_developer,libs/operamath,developer))

libs_operamath_runtime_SOURCES = $(libs_operamath_boot_INPUTS) $(libs_operamath_NEW_SOURCES)
libs_operamath_runtime_CFLAGS := $(LIB_OPERAMATH_CFLAGS_RUNTIME)
libs_operamath_runtime_ASFLAGS := $(LIB_OPERAMATH_ASFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_operamath_runtime,libs/operamath,runtime))

# libs/kernel
libs_kernel_NEW_SOURCES = $(filter-out src/libs/kernel/CreateItem.c src/libs/kernel/createBufferedMsg.c src/libs/kernel/createFIRQ.c src/libs/kernel/createHLInt.c src/libs/kernel/createIOReq.c src/libs/kernel/createMsg.c src/libs/kernel/createMsgPort.c src/libs/kernel/createNamedItem.c src/libs/kernel/createSema4.c src/libs/kernel/createSmallMsg.c src/libs/kernel/finditem.c src/libs/kernel/superdo.s src/libs/kernel/supervectors.s src/libs/kernel/usermodeserver.c,$(call component-sources,libs/kernel))
libs_kernel_boot_INPUTS := \
  src/libs/kernel/CreateItem.c \
  src/libs/kernel/createFIRQ.c \
  src/libs/kernel/createHLInt.c \
  src/libs/kernel/createIOReq.c \
  src/libs/kernel/finditem.c \
  src/libs/kernel/createSmallMsg.c \
  src/libs/kernel/createBufferedMsg.c \
  src/libs/kernel/createMsgPort.c \
  src/libs/kernel/createSema4.c \
  src/libs/kernel/createMsg.c \
  src/libs/kernel/createNamedItem.c \
  src/libs/kernel/usermodeserver.c \
  src/libs/kernel/superdo.s \
  src/libs/kernel/supervectors.s
libs_kernel_boot_SOURCES = $(libs_kernel_boot_INPUTS) $(libs_kernel_NEW_SOURCES)
libs_kernel_boot_CFLAGS := $(LIB_KERNEL_CFLAGS_BOOT)
libs_kernel_boot_ASFLAGS := $(LIB_KERNEL_ASFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,libs_kernel_boot,libs/kernel,boot))

libs_kernel_developer_SOURCES = $(libs_kernel_boot_INPUTS) $(libs_kernel_NEW_SOURCES)
libs_kernel_developer_CFLAGS := $(LIB_KERNEL_CFLAGS_DEVELOPER)
libs_kernel_developer_ASFLAGS := $(LIB_KERNEL_ASFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_kernel_developer,libs/kernel,developer))

libs_kernel_runtime_SOURCES = $(libs_kernel_boot_INPUTS) $(libs_kernel_NEW_SOURCES)
libs_kernel_runtime_CFLAGS := $(LIB_KERNEL_CFLAGS_RUNTIME)
libs_kernel_runtime_ASFLAGS := $(LIB_KERNEL_ASFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_kernel_runtime,libs/kernel,runtime))

# libs/debugger
libs_debugger_NEW_SOURCES = $(filter-out src/libs/debugger/builddate.c src/libs/debugger/debuggerfoliolib.c,$(call component-sources,libs/debugger))
libs_debugger_neutral_INPUTS := \
  src/libs/debugger/builddate.c
libs_debugger_neutral_SOURCES = $(libs_debugger_neutral_INPUTS)
libs_debugger_neutral_CFLAGS := $(LIB_DEBUGGER_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,libs_debugger_neutral,libs/debugger,neutral))

libs_debugger_developer_INPUTS := \
  src/libs/debugger/debuggerfoliolib.c
libs_debugger_developer_SOURCES = $(libs_debugger_developer_INPUTS) $(libs_debugger_NEW_SOURCES)
libs_debugger_developer_CFLAGS := $(LIB_DEBUGGER_CFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,libs_debugger_developer,libs/debugger,developer))

libs_debugger_runtime_SOURCES = $(libs_debugger_developer_INPUTS) $(libs_debugger_NEW_SOURCES)
libs_debugger_runtime_CFLAGS := $(LIB_DEBUGGER_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,libs_debugger_runtime,libs/debugger,runtime))

# startup
startup_neutral_INPUTS := \
  src/startup/cstartup.s \
  src/startup/threadstartup.s \
  src/startup/subroutinestartup.s
startup_neutral_SOURCES = $(startup_neutral_INPUTS) $(filter-out $(startup_neutral_INPUTS),$(call component-sources,startup))
startup_neutral_CFLAGS := $(LIB_CLIB_CFLAGS_COMMON)
startup_neutral_ASFLAGS := $(LIB_CLIB_ASFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,startup_neutral,startup,neutral))

# kernel/sherry
kernel_sherry_NEW_SOURCES = $(filter-out src/kernel/sherry/CopyArgsToStack.s src/kernel/sherry/Video6.s src/kernel/sherry/acs.s src/kernel/sherry/aif_reloc.s src/kernel/sherry/allocmem.c src/kernel/sherry/devices.c src/kernel/sherry/drivers.c src/kernel/sherry/exceptions.c src/kernel/sherry/fence.c src/kernel/sherry/firq.c src/kernel/sherry/folio.c src/kernel/sherry/gcio.c src/kernel/sherry/getpsr.s src/kernel/sherry/io.c src/kernel/sherry/isuser.c src/kernel/sherry/item.c src/kernel/sherry/kernelgfx.c src/kernel/sherry/main.c src/kernel/sherry/mem.c src/kernel/sherry/misc.s src/kernel/sherry/miscfuncs.c src/kernel/sherry/mmu.c src/kernel/sherry/olio.c src/kernel/sherry/otherdocs.c src/kernel/sherry/pagemem.c src/kernel/sherry/ports.c src/kernel/sherry/printf.c src/kernel/sherry/random.c src/kernel/sherry/rsa.c src/kernel/sherry/samplesystemtime.s src/kernel/sherry/semaphore.c src/kernel/sherry/sendio.c src/kernel/sherry/sherry.s src/kernel/sherry/signal.c src/kernel/sherry/ssio.c src/kernel/sherry/stack.c src/kernel/sherry/startup.s src/kernel/sherry/syserr.c src/kernel/sherry/sysinfo.c src/kernel/sherry/sysstate.c src/kernel/sherry/tags.c src/kernel/sherry/task.c src/kernel/sherry/timer.c src/kernel/sherry/timezone.c src/kernel/sherry/usermodeservices.c src/kernel/sherry/vdl.c src/kernel/sherry/zsio.c,$(call component-sources,kernel/sherry))
kernel_sherry_boot_INPUTS := \
  src/kernel/sherry/main.c \
  src/kernel/sherry/mem.c \
  src/kernel/sherry/io.c \
  src/kernel/sherry/item.c \
  src/kernel/sherry/semaphore.c \
  src/kernel/sherry/sendio.c \
  src/kernel/sherry/drivers.c \
  src/kernel/sherry/devices.c \
  src/kernel/sherry/timer.c \
  src/kernel/sherry/allocmem.c \
  src/kernel/sherry/isuser.c \
  src/kernel/sherry/pagemem.c \
  src/kernel/sherry/task.c \
  src/kernel/sherry/folio.c \
  src/kernel/sherry/ports.c \
  src/kernel/sherry/firq.c \
  src/kernel/sherry/mmu.c \
  src/kernel/sherry/exceptions.c \
  src/kernel/sherry/signal.c \
  src/kernel/sherry/printf.c \
  src/kernel/sherry/vdl.c \
  src/kernel/sherry/fence.c \
  src/kernel/sherry/kernelgfx.c \
  src/kernel/sherry/rsa.c \
  src/kernel/sherry/tags.c \
  src/kernel/sherry/syserr.c \
  src/kernel/sherry/random.c \
  src/kernel/sherry/stack.c \
  src/kernel/sherry/otherdocs.c \
  src/kernel/sherry/sysinfo.c \
  src/kernel/sherry/gcio.c \
  src/kernel/sherry/olio.c \
  src/kernel/sherry/ssio.c \
  src/kernel/sherry/zsio.c \
  src/kernel/sherry/usermodeservices.c \
  src/kernel/sherry/sysstate.c \
  src/kernel/sherry/miscfuncs.c \
  src/kernel/sherry/timezone.c \
  src/kernel/sherry/startup.s \
  src/kernel/sherry/acs.s \
  src/kernel/sherry/getpsr.s \
  src/kernel/sherry/sherry.s \
  src/kernel/sherry/Video6.s \
  src/kernel/sherry/CopyArgsToStack.s \
  src/kernel/sherry/samplesystemtime.s \
  src/kernel/sherry/misc.s \
  src/kernel/sherry/aif_reloc.s
kernel_sherry_boot_SOURCES = $(kernel_sherry_boot_INPUTS) $(kernel_sherry_NEW_SOURCES)
kernel_sherry_boot_CFLAGS := $(RUNTIME_SHERRY_CFLAGS_BOOT)
kernel_sherry_boot_ASFLAGS := $(RUNTIME_SHERRY_ASFLAGS_BOOT)
kernel_sherry_boot_Video6.s_HEADERS := $(ASM_HEADERS) src/include/kernel/Charset.a src/include/kernel/macros.a
kernel_sherry_boot_aif_reloc.s_FLAGS := -bigend -Apcs 3/32bit/SWST
$(eval $(call COMPONENT_TEMPLATE,kernel_sherry_boot,kernel/sherry,boot))

COMMON_NEUTRAL_STAMP_INPUTS := \
  src/common/builddate.c
kernel_sherry_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
kernel_sherry_neutral_CFLAGS := $(RUNTIME_SHERRY_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,kernel_sherry_neutral,kernel/sherry,neutral))

# kernel/operator
kernel_operator_NEW_SOURCES = $(filter-out src/kernel/operator/CDROMDriver.c src/kernel/operator/ControlPort.c src/kernel/operator/cdrom.c src/kernel/operator/duckandcover.c src/kernel/operator/eeprom.c src/kernel/operator/fmv.c src/kernel/operator/kernelcall.s src/kernel/operator/lccddriver.c src/kernel/operator/lomac.c src/kernel/operator/mac.c src/kernel/operator/math64.c src/kernel/operator/operator.c src/kernel/operator/putc.c src/kernel/operator/ramdevice.c src/kernel/operator/read4bytes.s src/kernel/operator/softreset.s src/kernel/operator/sportdev.c src/kernel/operator/sportxfer.s src/kernel/operator/timerdevice.c src/kernel/operator/xbusdevice.c,$(call component-sources,kernel/operator))
kernel_operator_runtime_INPUTS := \
  src/kernel/operator/operator.c \
  src/kernel/operator/ramdevice.c \
  src/kernel/operator/timerdevice.c \
  src/kernel/operator/xbusdevice.c \
  src/kernel/operator/duckandcover.c \
  src/kernel/operator/sportdev.c \
  src/kernel/operator/eeprom.c \
  src/kernel/operator/lomac.c \
  src/kernel/operator/cdrom.c \
  src/kernel/operator/mac.c \
  src/kernel/operator/math64.c \
  src/kernel/operator/lccddriver.c \
  src/kernel/operator/CDROMDriver.c \
  src/kernel/operator/ControlPort.c \
  src/kernel/operator/putc.c \
  src/kernel/operator/fmv.c
kernel_operator_runtime_SOURCES = $(kernel_operator_runtime_INPUTS) $(kernel_operator_NEW_SOURCES)
kernel_operator_runtime_CFLAGS := $(RUNTIME_OPERATOR_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,kernel_operator_runtime,kernel/operator,runtime))

kernel_operator_neutral_INPUTS := \
  src/common/builddate.c \
  src/kernel/operator/softreset.s \
  src/kernel/operator/read4bytes.s \
  src/kernel/operator/kernelcall.s \
  src/kernel/operator/sportxfer.s
kernel_operator_neutral_SOURCES = $(kernel_operator_neutral_INPUTS)
kernel_operator_neutral_CFLAGS := $(RUNTIME_OPERATOR_CFLAGS_STAMP)
kernel_operator_neutral_ASFLAGS := $(RUNTIME_OPERATOR_ASFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,kernel_operator_neutral,kernel/operator,neutral))

# kernel/filesystem
kernel_filesystem_NEW_SOURCES = $(filter-out src/kernel/filesystem/BarfFileSystem.c src/kernel/filesystem/DirectoryAccess.c src/kernel/filesystem/ExecuteSubroutine.s src/kernel/filesystem/FileDaemon.c src/kernel/filesystem/FileDaemonStartup.s src/kernel/filesystem/FileDriver.c src/kernel/filesystem/FileFolio.c src/kernel/filesystem/FileFolioMain.c src/kernel/filesystem/FileStream.c src/kernel/filesystem/LinkedMemFileSystem.c src/kernel/filesystem/LoadFile.c src/kernel/filesystem/MacFileSystem.c src/kernel/filesystem/MountFileSystem.c src/kernel/filesystem/MySysErr.c src/kernel/filesystem/OpenClose.c src/kernel/filesystem/autodocs.c src/kernel/filesystem/filesystemdefs.c,$(call component-sources,kernel/filesystem))
kernel_filesystem_boot_INPUTS := \
  src/kernel/filesystem/FileFolio.c \
  src/kernel/filesystem/FileDriver.c \
  src/kernel/filesystem/MountFileSystem.c \
  src/kernel/filesystem/filesystemdefs.c \
  src/kernel/filesystem/OpenClose.c \
  src/kernel/filesystem/FileDaemon.c \
  src/kernel/filesystem/FileFolioMain.c \
  src/kernel/filesystem/MacFileSystem.c \
  src/kernel/filesystem/MySysErr.c \
  src/kernel/filesystem/LinkedMemFileSystem.c \
  src/kernel/filesystem/FileStream.c \
  src/kernel/filesystem/DirectoryAccess.c \
  src/kernel/filesystem/LoadFile.c \
  src/kernel/filesystem/BarfFileSystem.c \
  src/kernel/filesystem/autodocs.c \
  src/kernel/filesystem/FileDaemonStartup.s \
  src/kernel/filesystem/ExecuteSubroutine.s
kernel_filesystem_boot_SOURCES = $(kernel_filesystem_boot_INPUTS) $(kernel_filesystem_NEW_SOURCES)
kernel_filesystem_boot_CFLAGS := $(RUNTIME_FS_CFLAGS_BOOT)
kernel_filesystem_boot_ASFLAGS := $(RUNTIME_FS_ASFLAGS_BOOT)
$(eval $(call COMPONENT_TEMPLATE,kernel_filesystem_boot,kernel/filesystem,boot))

kernel_filesystem_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
kernel_filesystem_neutral_CFLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,kernel_filesystem_neutral,kernel/filesystem,neutral))

# kernel/misc
kernel_misc_NEW_SOURCES = $(filter-out src/kernel/misc/initlist.c src/kernel/misc/list.s src/kernel/misc/main.c src/kernel/misc/memcpyset.s src/kernel/misc/sdiv.s src/kernel/misc/sdiv10.s src/kernel/misc/startup.s src/kernel/misc/udiv.s src/kernel/misc/udiv10.s,$(call component-sources,kernel/misc))
kernel_misc_neutral_INPUTS := \
  src/kernel/misc/main.c \
  src/kernel/misc/initlist.c \
  src/kernel/misc/startup.s \
  src/kernel/misc/memcpyset.s \
  src/kernel/misc/list.s \
  src/kernel/misc/sdiv.s \
  src/kernel/misc/sdiv10.s \
  src/kernel/misc/udiv.s \
  src/kernel/misc/udiv10.s
kernel_misc_neutral_SOURCES = $(kernel_misc_neutral_INPUTS) $(kernel_misc_NEW_SOURCES)
kernel_misc_neutral_CFLAGS := $(RUNTIME_MISC_CFLAGS_COMMON)
kernel_misc_neutral_ASFLAGS := $(RUNTIME_MISC_ASFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,kernel_misc_neutral,kernel/misc,neutral))

# kernel/dipir
kernel_dipir_NEW_SOURCES = $(filter-out src/kernel/dipir/appdigest.c src/kernel/dipir/cddipir.s src/kernel/dipir/cdromdipir.c src/kernel/dipir/dipirutils.c src/kernel/dipir/display.c src/kernel/dipir/rand.c src/kernel/dipir/rangerand.s,$(call component-sources,kernel/dipir))
kernel_dipir_dipir_INPUTS := \
  src/kernel/dipir/dipirutils.c \
  src/kernel/dipir/rand.c \
  src/kernel/dipir/cdromdipir.c \
  src/kernel/dipir/appdigest.c \
  src/kernel/dipir/display.c \
  src/kernel/dipir/cddipir.s \
  src/kernel/dipir/rangerand.s
kernel_dipir_dipir_SOURCES = $(kernel_dipir_dipir_INPUTS) $(kernel_dipir_NEW_SOURCES)
kernel_dipir_dipir_CFLAGS := $(RUNTIME_CDDIPIR_CFLAGS_COMMON_NOSWST_APPSPLASH)
kernel_dipir_dipir_ASFLAGS := $(RUNTIME_CDDIPIR_ASFLAGS_COMMON)
kernel_dipir_dipir_dipirutils.c_FLAGS := $(RUNTIME_CDDIPIR_CFLAGS_COMMON_NOSWST)
kernel_dipir_dipir_rand.c_FLAGS := $(RUNTIME_CDDIPIR_CFLAGS_COMMON_NOSWST)
$(eval $(call COMPONENT_TEMPLATE,kernel_dipir_dipir,kernel/dipir,dipir))

# folios/audio
folios_audio_NEW_SOURCES = $(filter-out src/folios/audio/ConvertIEEEFP.c src/folios/audio/audio_attachments.c src/folios/audio/audio_envelopes.c src/folios/audio/audio_errors.c src/folios/audio/audio_folio.c src/folios/audio/audio_instr.c src/folios/audio/audio_knob.c src/folios/audio/audio_misc.c src/folios/audio/audio_probe.c src/folios/audio/audio_samples.c src/folios/audio/audio_timer.c src/folios/audio/audio_tuning.c src/folios/audio/dspp_duck.c src/folios/audio/dspp_instr.c src/folios/audio/dspp_knobs.c src/folios/audio/dspp_loader.c src/folios/audio/dspp_touch.c src/folios/audio/dspp_touch_anvil.c src/folios/audio/dspp_touch_bulldog.c src/folios/audio/ezmem_tools.c src/folios/audio/table_alloc.c,$(call component-sources,folios/audio))
folios_audio_runtime_INPUTS := \
  src/folios/audio/audio_folio.c \
  src/folios/audio/audio_instr.c \
  src/folios/audio/audio_knob.c \
  src/folios/audio/audio_samples.c \
  src/folios/audio/audio_timer.c \
  src/folios/audio/audio_probe.c \
  src/folios/audio/audio_envelopes.c \
  src/folios/audio/audio_attachments.c \
  src/folios/audio/audio_tuning.c \
  src/folios/audio/audio_misc.c \
  src/folios/audio/audio_errors.c \
  src/folios/audio/dspp_instr.c \
  src/folios/audio/dspp_loader.c \
  src/folios/audio/dspp_knobs.c \
  src/folios/audio/dspp_touch.c \
  src/folios/audio/dspp_duck.c \
  src/folios/audio/dspp_touch_anvil.c \
  src/folios/audio/dspp_touch_bulldog.c \
  src/folios/audio/ConvertIEEEFP.c \
  src/folios/audio/ezmem_tools.c \
  src/folios/audio/table_alloc.c
folios_audio_runtime_SOURCES = $(folios_audio_runtime_INPUTS) $(folios_audio_NEW_SOURCES)
folios_audio_runtime_CFLAGS := $(RUNTIME_AUDIO_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,folios_audio_runtime,folios/audio,runtime))

folios_audio_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
folios_audio_neutral_CFLAGS := $(RUNTIME_AUDIO_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,folios_audio_neutral,folios/audio,neutral))

# folios/graphics
folios_graphics_NEW_SOURCES = $(filter-out src/folios/graphics/bitmap.c src/folios/graphics/createscreengroup.c src/folios/graphics/debug.c src/folios/graphics/error.c src/folios/graphics/firq.c src/folios/graphics/grafboot.c src/folios/graphics/graftext.c src/folios/graphics/intgraf.c src/folios/graphics/kludge.c src/folios/graphics/operator.c src/folios/graphics/overlay.c src/folios/graphics/query.c src/folios/graphics/render.c src/folios/graphics/screen.c src/folios/graphics/setwatchdog.c src/folios/graphics/text_deffont.c src/folios/graphics/vblmgr.c src/folios/graphics/vdl.c,$(call component-sources,folios/graphics))
folios_graphics_runtime_INPUTS := \
  src/folios/graphics/grafboot.c \
  src/folios/graphics/operator.c \
  src/folios/graphics/debug.c \
  src/folios/graphics/error.c \
  src/folios/graphics/firq.c \
  src/folios/graphics/intgraf.c \
  src/folios/graphics/render.c \
  src/folios/graphics/screen.c \
  src/folios/graphics/graftext.c \
  src/folios/graphics/text_deffont.c \
  src/folios/graphics/createscreengroup.c \
  src/folios/graphics/vdl.c \
  src/folios/graphics/setwatchdog.c \
  src/folios/graphics/kludge.c \
  src/folios/graphics/bitmap.c \
  src/folios/graphics/query.c \
  src/folios/graphics/overlay.c \
  src/folios/graphics/vblmgr.c
folios_graphics_runtime_SOURCES = $(folios_graphics_runtime_INPUTS) $(folios_graphics_NEW_SOURCES)
folios_graphics_runtime_CFLAGS := $(RUNTIME_GRAPHICS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,folios_graphics_runtime,folios/graphics,runtime))

folios_graphics_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
folios_graphics_neutral_CFLAGS := $(RUNTIME_GRAPHICS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,folios_graphics_neutral,folios/graphics,neutral))

# folios/operamath
folios_operamath_NEW_SOURCES = $(filter-out src/folios/operamath/autodocs.c src/folios/operamath/divsf16.s src/folios/operamath/divuf16.s src/folios/operamath/hardmath.c src/folios/operamath/hardmath_asm.s src/folios/operamath/mathboot.c src/folios/operamath/mathfolio.c src/folios/operamath/mathfolio_asm.s src/folios/operamath/mulsf16.s src/folios/operamath/muluf16.s,$(call component-sources,folios/operamath))
folios_operamath_runtime_INPUTS := \
  src/folios/operamath/mathboot.c \
  src/folios/operamath/mathfolio.c \
  src/folios/operamath/hardmath.c \
  src/folios/operamath/autodocs.c \
  src/folios/operamath/mathfolio_asm.s \
  src/folios/operamath/hardmath_asm.s \
  src/folios/operamath/divuf16.s \
  src/folios/operamath/divsf16.s \
  src/folios/operamath/muluf16.s \
  src/folios/operamath/mulsf16.s \
  src/common/operamath/divs64.s \
  src/common/operamath/muls32_64.s \
  src/common/operamath/sqrtf16.s
folios_operamath_runtime_SOURCES = $(folios_operamath_runtime_INPUTS) $(folios_operamath_NEW_SOURCES)
folios_operamath_runtime_CFLAGS := $(LIB_OPERAMATH_CFLAGS_RUNTIME)
folios_operamath_runtime_ASFLAGS := $(LIB_OPERAMATH_ASFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,folios_operamath_runtime,folios/operamath,runtime))

folios_operamath_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
folios_operamath_neutral_CFLAGS := $(LIB_OPERAMATH_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,folios_operamath_neutral,folios/operamath,neutral))

# folios/international
folios_international_NEW_SOURCES = $(filter-out src/folios/international/autodocs.c src/folios/international/englishdriver.c src/folios/international/externalcode.c src/folios/international/formatdate.c src/folios/international/formatnumber.c src/folios/international/international_folio.c src/folios/international/locales.c src/folios/international/transliterate.c src/folios/international/usermodeserver.c src/folios/international/utils.c,$(call component-sources,folios/international))
folios_international_runtime_INPUTS := \
  src/folios/international/international_folio.c \
  src/folios/international/formatdate.c \
  src/folios/international/formatnumber.c \
  src/folios/international/locales.c \
  src/folios/international/autodocs.c \
  src/folios/international/transliterate.c \
  src/folios/international/externalcode.c \
  src/folios/international/englishdriver.c \
  src/folios/international/usermodeserver.c \
  src/folios/international/utils.c
folios_international_runtime_SOURCES = $(folios_international_runtime_INPUTS) $(folios_international_NEW_SOURCES)
folios_international_runtime_CFLAGS := $(RUNTIME_INTERNATIONAL_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,folios_international_runtime,folios/international,runtime))

folios_international_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
folios_international_neutral_CFLAGS := $(RUNTIME_INTERNATIONAL_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,folios_international_neutral,folios/international,neutral))

# folios/jstring
folios_jstring_NEW_SOURCES = $(filter-out src/folios/jstring/autodocs.c src/folios/jstring/jconversions.c src/folios/jstring/jstring_folio.c src/folios/jstring/tables.c,$(call component-sources,folios/jstring))
folios_jstring_runtime_INPUTS := \
  src/folios/jstring/jstring_folio.c \
  src/folios/jstring/jconversions.c \
  src/folios/jstring/tables.c \
  src/folios/jstring/autodocs.c
folios_jstring_runtime_SOURCES = $(folios_jstring_runtime_INPUTS) $(folios_jstring_NEW_SOURCES)
folios_jstring_runtime_CFLAGS := $(RUNTIME_JSTRING_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,folios_jstring_runtime,folios/jstring,runtime))

folios_jstring_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
folios_jstring_neutral_CFLAGS := $(RUNTIME_JSTRING_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,folios_jstring_neutral,folios/jstring,neutral))

# folios/compression
folios_compression_NEW_SOURCES = $(filter-out src/folios/compression/addstring.c src/folios/compression/autodocs.c src/folios/compression/compress.c src/folios/compression/compression_folio.c src/folios/compression/decompress.c,$(call component-sources,folios/compression))
folios_compression_runtime_INPUTS := \
  src/folios/compression/compression_folio.c \
  src/folios/compression/compress.c \
  src/folios/compression/decompress.c \
  src/folios/compression/autodocs.c \
  src/folios/compression/addstring.c
folios_compression_runtime_SOURCES = $(folios_compression_runtime_INPUTS) $(folios_compression_NEW_SOURCES)
folios_compression_runtime_CFLAGS := $(RUNTIME_COMPRESSION_CFLAGS_RUNTIME)
folios_compression_runtime_addstring.c_FLAGS := $(RUNTIME_COMPRESSION_CFLAGS_RUNTIME_DEBUG)
$(eval $(call COMPONENT_TEMPLATE,folios_compression_runtime,folios/compression,runtime))

folios_compression_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
folios_compression_neutral_CFLAGS := $(RUNTIME_COMPRESSION_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,folios_compression_neutral,folios/compression,neutral))

# folios/debugger
folios_debugger_NEW_SOURCES = $(filter-out src/folios/debugger/debuggerfolio.c src/folios/debugger/debuggerfolioasm.s src/folios/debugger/debuggeruser.c src/folios/debugger/switrace.c,$(call component-sources,folios/debugger))
folios_debugger_developer_INPUTS := \
  src/folios/debugger/debuggerfolio.c \
  src/folios/debugger/debuggeruser.c \
  src/folios/debugger/switrace.c \
  src/folios/debugger/debuggerfolioasm.s
folios_debugger_developer_SOURCES = $(folios_debugger_developer_INPUTS) $(folios_debugger_NEW_SOURCES)
folios_debugger_developer_CFLAGS := $(RUNTIME_DEBUGGER_CFLAGS_DEVELOPER)
folios_debugger_developer_ASFLAGS := $(RUNTIME_DEBUGGER_ASFLAGS_DEVELOPER)
$(eval $(call COMPONENT_TEMPLATE,folios_debugger_developer,folios/debugger,developer))

folios_debugger_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
folios_debugger_neutral_CFLAGS := $(RUNTIME_DEBUGGER_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,folios_debugger_neutral,folios/debugger,neutral))

# apps/shell
apps_shell_NEW_SOURCES = $(filter-out src/apps/shell/autodocs.c src/apps/shell/errors.c src/apps/shell/intcmds.c src/apps/shell/launchapp.c src/apps/shell/shell.c,$(call component-sources,apps/shell))
apps_shell_runtime_INPUTS := \
  src/apps/shell/shell.c \
  src/apps/shell/intcmds.c \
  src/apps/shell/errors.c \
  src/apps/shell/launchapp.c \
  src/apps/shell/autodocs.c
apps_shell_runtime_SOURCES = $(apps_shell_runtime_INPUTS) $(apps_shell_NEW_SOURCES)
apps_shell_runtime_CFLAGS := $(SHELL_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,apps_shell_runtime,apps/shell,runtime))

apps_shell_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
apps_shell_neutral_CFLAGS := $(SHELL_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_shell_neutral,apps/shell,neutral))

# drivers/tuners/access
drivers_tuners_access_NEW_SOURCES = $(filter-out src/drivers/tuners/access/AccessDelete.c src/drivers/tuners/access/AccessFileGet.c src/drivers/tuners/access/AccessLoad.c src/drivers/tuners/access/AccessSave.c src/drivers/tuners/access/AccessText.c src/drivers/tuners/access/AccessTwoButton.c src/drivers/tuners/access/AccessUtility.c src/drivers/tuners/access/DirectoryHelper.c src/drivers/tuners/access/FilesView.c src/drivers/tuners/access/doaccess.c,$(call component-sources,drivers/tuners/access))
drivers_tuners_access_runtime_INPUTS := \
  src/drivers/tuners/access/AccessUtility.c \
  src/drivers/tuners/access/AccessTwoButton.c \
  src/drivers/tuners/access/AccessSave.c \
  src/drivers/tuners/access/AccessText.c \
  src/drivers/tuners/access/doaccess.c \
  src/drivers/tuners/access/AccessDelete.c \
  src/drivers/tuners/access/AccessFileGet.c \
  src/drivers/tuners/access/DirectoryHelper.c \
  src/drivers/tuners/access/FilesView.c \
  src/drivers/tuners/access/AccessLoad.c
drivers_tuners_access_runtime_SOURCES = $(drivers_tuners_access_runtime_INPUTS) $(drivers_tuners_access_NEW_SOURCES)
drivers_tuners_access_runtime_CFLAGS := $(SHELL_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_tuners_access_runtime,drivers/tuners/access,runtime))

drivers_tuners_access_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_tuners_access_neutral_CFLAGS := $(SHELL_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_tuners_access_neutral,drivers/tuners/access,neutral))

# apps/eventbroker
apps_eventbroker_NEW_SOURCES = $(filter-out src/apps/eventbroker/ControlPadDriver.c src/apps/eventbroker/DefaultDriver.c src/apps/eventbroker/DummyPutc.c src/apps/eventbroker/EventBroker.c src/apps/eventbroker/RegisterGlue.s src/apps/eventbroker/SplitterDriver.c src/apps/eventbroker/autodocs.c,$(call component-sources,apps/eventbroker))
apps_eventbroker_runtime_INPUTS := \
  src/apps/eventbroker/EventBroker.c \
  src/apps/eventbroker/ControlPadDriver.c \
  src/apps/eventbroker/DefaultDriver.c \
  src/apps/eventbroker/SplitterDriver.c \
  src/apps/eventbroker/DummyPutc.c \
  src/apps/eventbroker/autodocs.c \
  src/apps/eventbroker/RegisterGlue.s
apps_eventbroker_runtime_SOURCES = $(apps_eventbroker_runtime_INPUTS) $(apps_eventbroker_NEW_SOURCES)
apps_eventbroker_runtime_CFLAGS := $(RUNTIME_EVENTBROKER_CFLAGS_RUNTIME)
apps_eventbroker_runtime_ASFLAGS := $(RUNTIME_EVENTBROKER_ASFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,apps_eventbroker_runtime,apps/eventbroker,runtime))

apps_eventbroker_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
apps_eventbroker_neutral_CFLAGS := $(CPORT_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_eventbroker_neutral,apps/eventbroker,neutral))

# drivers/controlport/stick
drivers_controlport_stick_NEW_SOURCES = $(filter-out src/drivers/controlport/stick/StickDriver.c,$(call component-sources,drivers/controlport/stick))
drivers_controlport_stick_neutral_INPUTS := \
  src/drivers/controlport/stick/StickDriver.c \
  src/common/builddate.c \
  src/common/controlport/DriverletGlue.s
drivers_controlport_stick_neutral_SOURCES = $(drivers_controlport_stick_neutral_INPUTS) $(drivers_controlport_stick_NEW_SOURCES)
drivers_controlport_stick_neutral_CFLAGS := $(CPORT_CFLAGS_COMMON)
drivers_controlport_stick_neutral_ASFLAGS := $(CPORT_ASFLAGS_COMMON)
drivers_controlport_stick_neutral_builddate.c_FLAGS := $(CPORT_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_controlport_stick_neutral,drivers/controlport/stick,neutral))

# drivers/controlport/glasses
drivers_controlport_glasses_NEW_SOURCES = $(filter-out src/drivers/controlport/glasses/GlassesDriver.c,$(call component-sources,drivers/controlport/glasses))
drivers_controlport_glasses_neutral_INPUTS := \
  src/drivers/controlport/glasses/GlassesDriver.c \
  src/common/builddate.c \
  src/common/controlport/DriverletGlue.s
drivers_controlport_glasses_neutral_SOURCES = $(drivers_controlport_glasses_neutral_INPUTS) $(drivers_controlport_glasses_NEW_SOURCES)
drivers_controlport_glasses_neutral_CFLAGS := $(CPORT_CFLAGS_COMMON)
drivers_controlport_glasses_neutral_ASFLAGS := $(CPORT_ASFLAGS_COMMON)
drivers_controlport_glasses_neutral_builddate.c_FLAGS := $(CPORT_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_controlport_glasses_neutral,drivers/controlport/glasses,neutral))

# drivers/controlport/mouse
drivers_controlport_mouse_NEW_SOURCES = $(filter-out src/drivers/controlport/mouse/MouseDriver.c,$(call component-sources,drivers/controlport/mouse))
drivers_controlport_mouse_neutral_INPUTS := \
  src/drivers/controlport/mouse/MouseDriver.c \
  src/common/builddate.c \
  src/common/controlport/DriverletGlue.s
drivers_controlport_mouse_neutral_SOURCES = $(drivers_controlport_mouse_neutral_INPUTS) $(drivers_controlport_mouse_NEW_SOURCES)
drivers_controlport_mouse_neutral_CFLAGS := $(CPORT_CFLAGS_COMMON)
drivers_controlport_mouse_neutral_ASFLAGS := $(CPORT_ASFLAGS_COMMON)
drivers_controlport_mouse_neutral_builddate.c_FLAGS := $(CPORT_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_controlport_mouse_neutral,drivers/controlport/mouse,neutral))

# drivers/controlport/lightgun
drivers_controlport_lightgun_NEW_SOURCES = $(filter-out src/drivers/controlport/lightgun/LightGunRom.c,$(call component-sources,drivers/controlport/lightgun))
drivers_controlport_lightgun_neutral_INPUTS := \
  src/drivers/controlport/lightgun/LightGunRom.c \
  src/common/builddate.c \
  src/common/controlport/DriverletGlue.s
drivers_controlport_lightgun_neutral_SOURCES = $(drivers_controlport_lightgun_neutral_INPUTS) $(drivers_controlport_lightgun_NEW_SOURCES)
drivers_controlport_lightgun_neutral_CFLAGS := $(CPORT_CFLAGS_COMMON)
drivers_controlport_lightgun_neutral_ASFLAGS := $(CPORT_ASFLAGS_COMMON)
drivers_controlport_lightgun_neutral_builddate.c_FLAGS := $(CPORT_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_controlport_lightgun_neutral,drivers/controlport/lightgun,neutral))

# drivers/languages/fr
drivers_languages_fr_NEW_SOURCES = $(filter-out src/drivers/languages/fr/fr.c,$(call component-sources,drivers/languages/fr))
drivers_languages_fr_runtime_INPUTS := \
  src/drivers/languages/fr/fr.c
drivers_languages_fr_runtime_SOURCES = $(drivers_languages_fr_runtime_INPUTS) $(drivers_languages_fr_NEW_SOURCES)
drivers_languages_fr_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_fr_runtime,drivers/languages/fr,runtime))

drivers_languages_fr_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_fr_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_fr_neutral,drivers/languages/fr,neutral))

# drivers/languages/it
drivers_languages_it_NEW_SOURCES = $(filter-out src/drivers/languages/it/it.c,$(call component-sources,drivers/languages/it))
drivers_languages_it_runtime_INPUTS := \
  src/drivers/languages/it/it.c
drivers_languages_it_runtime_SOURCES = $(drivers_languages_it_runtime_INPUTS) $(drivers_languages_it_NEW_SOURCES)
drivers_languages_it_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_it_runtime,drivers/languages/it,runtime))

drivers_languages_it_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_it_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_it_neutral,drivers/languages/it,neutral))

# drivers/languages/nl
drivers_languages_nl_NEW_SOURCES = $(filter-out src/drivers/languages/nl/nl.c,$(call component-sources,drivers/languages/nl))
drivers_languages_nl_runtime_INPUTS := \
  src/drivers/languages/nl/nl.c
drivers_languages_nl_runtime_SOURCES = $(drivers_languages_nl_runtime_INPUTS) $(drivers_languages_nl_NEW_SOURCES)
drivers_languages_nl_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_nl_runtime,drivers/languages/nl,runtime))

drivers_languages_nl_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_nl_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_nl_neutral,drivers/languages/nl,neutral))

# drivers/languages/de
drivers_languages_de_NEW_SOURCES = $(filter-out src/drivers/languages/de/de.c,$(call component-sources,drivers/languages/de))
drivers_languages_de_runtime_INPUTS := \
  src/drivers/languages/de/de.c
drivers_languages_de_runtime_SOURCES = $(drivers_languages_de_runtime_INPUTS) $(drivers_languages_de_NEW_SOURCES)
drivers_languages_de_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_de_runtime,drivers/languages/de,runtime))

drivers_languages_de_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_de_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_de_neutral,drivers/languages/de,neutral))

# drivers/languages/pt
drivers_languages_pt_NEW_SOURCES = $(filter-out src/drivers/languages/pt/pt.c,$(call component-sources,drivers/languages/pt))
drivers_languages_pt_runtime_INPUTS := \
  src/drivers/languages/pt/pt.c
drivers_languages_pt_runtime_SOURCES = $(drivers_languages_pt_runtime_INPUTS) $(drivers_languages_pt_NEW_SOURCES)
drivers_languages_pt_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_pt_runtime,drivers/languages/pt,runtime))

drivers_languages_pt_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_pt_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_pt_neutral,drivers/languages/pt,neutral))

# drivers/languages/da
drivers_languages_da_NEW_SOURCES = $(filter-out src/drivers/languages/da/da.c,$(call component-sources,drivers/languages/da))
drivers_languages_da_runtime_INPUTS := \
  src/drivers/languages/da/da.c
drivers_languages_da_runtime_SOURCES = $(drivers_languages_da_runtime_INPUTS) $(drivers_languages_da_NEW_SOURCES)
drivers_languages_da_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_da_runtime,drivers/languages/da,runtime))

drivers_languages_da_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_da_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_da_neutral,drivers/languages/da,neutral))

# drivers/languages/ja
drivers_languages_ja_NEW_SOURCES = $(filter-out src/drivers/languages/ja/ja.c,$(call component-sources,drivers/languages/ja))
drivers_languages_ja_runtime_INPUTS := \
  src/drivers/languages/ja/ja.c
drivers_languages_ja_runtime_SOURCES = $(drivers_languages_ja_runtime_INPUTS) $(drivers_languages_ja_NEW_SOURCES)
drivers_languages_ja_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_ja_runtime,drivers/languages/ja,runtime))

drivers_languages_ja_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_ja_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_ja_neutral,drivers/languages/ja,neutral))

# drivers/languages/es
drivers_languages_es_NEW_SOURCES = $(filter-out src/drivers/languages/es/es.c,$(call component-sources,drivers/languages/es))
drivers_languages_es_runtime_INPUTS := \
  src/drivers/languages/es/es.c
drivers_languages_es_runtime_SOURCES = $(drivers_languages_es_runtime_INPUTS) $(drivers_languages_es_NEW_SOURCES)
drivers_languages_es_runtime_CFLAGS := $(LANGUAGE_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_es_runtime,drivers/languages/es,runtime))

drivers_languages_es_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_languages_es_neutral_CFLAGS := $(LANGUAGE_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_languages_es_neutral,drivers/languages/es,neutral))

# drivers/devices/ns
drivers_devices_ns_NEW_SOURCES = $(filter-out src/drivers/devices/ns/nsio.c,$(call component-sources,drivers/devices/ns))
drivers_devices_ns_runtime_INPUTS := \
  src/drivers/devices/ns/nsio.c
drivers_devices_ns_runtime_SOURCES = $(drivers_devices_ns_runtime_INPUTS) $(drivers_devices_ns_NEW_SOURCES)
drivers_devices_ns_runtime_CFLAGS := $(RUNTIME_NS_CFLAGS_RUNTIME)
$(eval $(call COMPONENT_TEMPLATE,drivers_devices_ns_runtime,drivers/devices/ns,runtime))

drivers_devices_ns_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_devices_ns_neutral_CFLAGS := $(RUNTIME_NS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_devices_ns_neutral,drivers/devices/ns,neutral))

# drivers/devices/fmv
drivers_devices_fmv_NEW_SOURCES = $(filter-out src/drivers/devices/fmv/AV110.c src/drivers/devices/fmv/CL450.c src/drivers/devices/fmv/CL450Diags.c src/drivers/devices/fmv/FMVAudioDriver.c src/drivers/devices/fmv/FMVDriver.c src/drivers/devices/fmv/FMVROM.c src/drivers/devices/fmv/FMVVideoDriver.c src/drivers/devices/fmv/Woody.c src/drivers/devices/fmv/installFMVDriver.c,$(call component-sources,drivers/devices/fmv))
drivers_devices_fmv_runtime_INPUTS := \
  src/drivers/devices/fmv/AV110.c \
  src/drivers/devices/fmv/CL450.c \
  src/drivers/devices/fmv/CL450Diags.c \
  src/drivers/devices/fmv/FMVAudioDriver.c \
  src/drivers/devices/fmv/FMVDriver.c \
  src/drivers/devices/fmv/FMVROM.c \
  src/drivers/devices/fmv/FMVVideoDriver.c \
  src/drivers/devices/fmv/Woody.c \
  src/drivers/devices/fmv/installFMVDriver.c
drivers_devices_fmv_runtime_SOURCES = $(drivers_devices_fmv_runtime_INPUTS) $(drivers_devices_fmv_NEW_SOURCES)
drivers_devices_fmv_runtime_CFLAGS := $(RUNTIME_FMV_CFLAGS_RUNTIME)
drivers_devices_fmv_runtime_CL450.c_FLAGS := $(RUNTIME_FMV_CFLAGS_RUNTIME_DEBUG)
$(eval $(call COMPONENT_TEMPLATE,drivers_devices_fmv_runtime,drivers/devices/fmv,runtime))

drivers_devices_fmv_neutral_SOURCES = $(COMMON_NEUTRAL_STAMP_INPUTS)
drivers_devices_fmv_neutral_CFLAGS := $(RUNTIME_FMV_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,drivers_devices_fmv_neutral,drivers/devices/fmv,neutral))

# apps/ls
apps_ls_NEW_SOURCES = $(filter-out src/apps/ls/ls.c,$(call component-sources,apps/ls))
apps_ls_neutral_INPUTS := \
  src/apps/ls/ls.c \
  src/common/builddate.c
apps_ls_neutral_SOURCES = $(apps_ls_neutral_INPUTS) $(apps_ls_NEW_SOURCES)
apps_ls_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_ls_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_ls_neutral,apps/ls,neutral))

# apps/walker
apps_walker_NEW_SOURCES = $(filter-out src/apps/walker/Walker.c,$(call component-sources,apps/walker))
apps_walker_neutral_INPUTS := \
  src/apps/walker/Walker.c \
  src/common/builddate.c
apps_walker_neutral_SOURCES = $(apps_walker_neutral_INPUTS) $(apps_walker_NEW_SOURCES)
apps_walker_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_walker_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_walker_neutral,apps/walker,neutral))

# apps/type
apps_type_NEW_SOURCES = $(filter-out src/apps/type/type.c,$(call component-sources,apps/type))
apps_type_neutral_INPUTS := \
  src/apps/type/type.c \
  src/common/builddate.c
apps_type_neutral_SOURCES = $(apps_type_neutral_INPUTS) $(apps_type_NEW_SOURCES)
apps_type_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_type_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_type_neutral,apps/type,neutral))

# apps/bangon
apps_bangon_NEW_SOURCES = $(filter-out src/apps/bangon/bangon.c,$(call component-sources,apps/bangon))
apps_bangon_neutral_INPUTS := \
  src/apps/bangon/bangon.c \
  src/common/builddate.c
apps_bangon_neutral_SOURCES = $(apps_bangon_neutral_INPUTS) $(apps_bangon_NEW_SOURCES)
apps_bangon_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_bangon_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_bangon_neutral,apps/bangon,neutral))

# apps/certify
apps_certify_NEW_SOURCES = $(filter-out src/apps/certify/certify.c,$(call component-sources,apps/certify))
apps_certify_neutral_INPUTS := \
  src/apps/certify/certify.c \
  src/common/builddate.c
apps_certify_neutral_SOURCES = $(apps_certify_neutral_INPUTS) $(apps_certify_NEW_SOURCES)
apps_certify_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_certify_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_certify_neutral,apps/certify,neutral))

# apps/cdrom
apps_cdrom_NEW_SOURCES = $(filter-out src/apps/cdrom/cdrom.c,$(call component-sources,apps/cdrom))
apps_cdrom_neutral_INPUTS := \
  src/apps/cdrom/cdrom.c \
  src/common/builddate.c
apps_cdrom_neutral_SOURCES = $(apps_cdrom_neutral_INPUTS) $(apps_cdrom_NEW_SOURCES)
apps_cdrom_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_cdrom_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_cdrom_neutral,apps/cdrom,neutral))

# apps/fscheck
apps_fscheck_NEW_SOURCES = $(filter-out src/apps/fscheck/fscheck.c,$(call component-sources,apps/fscheck))
apps_fscheck_neutral_INPUTS := \
  src/apps/fscheck/fscheck.c \
  src/common/builddate.c
apps_fscheck_neutral_SOURCES = $(apps_fscheck_neutral_INPUTS) $(apps_fscheck_NEW_SOURCES)
apps_fscheck_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_fscheck_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_fscheck_neutral,apps/fscheck,neutral))

# apps/lmadm
apps_lmadm_NEW_SOURCES = $(filter-out src/apps/lmadm/lmadm.c,$(call component-sources,apps/lmadm))
apps_lmadm_neutral_INPUTS := \
  src/apps/lmadm/lmadm.c \
  src/common/builddate.c
apps_lmadm_neutral_SOURCES = $(apps_lmadm_neutral_INPUTS) $(apps_lmadm_NEW_SOURCES)
apps_lmadm_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_lmadm_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_lmadm_neutral,apps/lmadm,neutral))

# apps/lmdump
apps_lmdump_NEW_SOURCES = $(filter-out src/apps/lmdump/lmdump.c,$(call component-sources,apps/lmdump))
apps_lmdump_neutral_INPUTS := \
  src/apps/lmdump/lmdump.c \
  src/common/builddate.c
apps_lmdump_neutral_SOURCES = $(apps_lmdump_neutral_INPUTS) $(apps_lmdump_NEW_SOURCES)
apps_lmdump_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_lmdump_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_lmdump_neutral,apps/lmdump,neutral))

# apps/delete
apps_delete_NEW_SOURCES = $(filter-out src/apps/delete/delete.c,$(call component-sources,apps/delete))
apps_delete_neutral_INPUTS := \
  src/apps/delete/delete.c \
  src/common/builddate.c
apps_delete_neutral_SOURCES = $(apps_delete_neutral_INPUTS) $(apps_delete_NEW_SOURCES)
apps_delete_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_delete_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_delete_neutral,apps/delete,neutral))

# apps/copy
apps_copy_NEW_SOURCES = $(filter-out src/apps/copy/copy.c,$(call component-sources,apps/copy))
apps_copy_neutral_INPUTS := \
  src/apps/copy/copy.c \
  src/common/builddate.c
apps_copy_neutral_SOURCES = $(apps_copy_neutral_INPUTS) $(apps_copy_NEW_SOURCES)
apps_copy_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_copy_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_copy_neutral,apps/copy,neutral))

# apps/dismount
apps_dismount_NEW_SOURCES = $(filter-out src/apps/dismount/dismount.c,$(call component-sources,apps/dismount))
apps_dismount_neutral_INPUTS := \
  src/apps/dismount/dismount.c \
  src/common/builddate.c
apps_dismount_neutral_SOURCES = $(apps_dismount_neutral_INPUTS) $(apps_dismount_NEW_SOURCES)
apps_dismount_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_dismount_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_dismount_neutral,apps/dismount,neutral))

# apps/format
apps_format_NEW_SOURCES = $(filter-out src/apps/format/format.c,$(call component-sources,apps/format))
apps_format_neutral_INPUTS := \
  src/apps/format/format.c \
  src/common/builddate.c
apps_format_neutral_SOURCES = $(apps_format_neutral_INPUTS) $(apps_format_NEW_SOURCES)
apps_format_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_format_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_format_neutral,apps/format,neutral))

# apps/mount
apps_mount_NEW_SOURCES = $(filter-out src/apps/mount/mount.c,$(call component-sources,apps/mount))
apps_mount_neutral_INPUTS := \
  src/apps/mount/mount.c \
  src/common/builddate.c
apps_mount_neutral_SOURCES = $(apps_mount_neutral_INPUTS) $(apps_mount_NEW_SOURCES)
apps_mount_neutral_CFLAGS := $(FS_PROGRAM_CFLAGS_COMMON)
apps_mount_neutral_builddate.c_FLAGS := $(RUNTIME_FS_CFLAGS_STAMP)
$(eval $(call COMPONENT_TEMPLATE,apps_mount_neutral,apps/mount,neutral))

# apps/eeprom
apps_eeprom_NEW_SOURCES = $(filter-out src/apps/eeprom/eeprom.c,$(call component-sources,apps/eeprom))
apps_eeprom_neutral_INPUTS := \
  src/apps/eeprom/eeprom.c
apps_eeprom_neutral_SOURCES = $(apps_eeprom_neutral_INPUTS) $(apps_eeprom_NEW_SOURCES)
apps_eeprom_neutral_CFLAGS := $(SYSTEM_PROGRAM_CFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,apps_eeprom_neutral,apps/eeprom,neutral))

# apps/gdbug
apps_gdbug_NEW_SOURCES = $(filter-out src/apps/gdbug/gdbug.c,$(call component-sources,apps/gdbug))
apps_gdbug_neutral_INPUTS := \
  src/apps/gdbug/gdbug.c
apps_gdbug_neutral_SOURCES = $(apps_gdbug_neutral_INPUTS) $(apps_gdbug_NEW_SOURCES)
apps_gdbug_neutral_CFLAGS := $(SYSTEM_PROGRAM_CFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,apps_gdbug_neutral,apps/gdbug,neutral))

# apps/items
apps_items_NEW_SOURCES = $(filter-out src/apps/items/items.c,$(call component-sources,apps/items))
apps_items_neutral_INPUTS := \
  src/apps/items/items.c
apps_items_neutral_SOURCES = $(apps_items_neutral_INPUTS) $(apps_items_NEW_SOURCES)
apps_items_neutral_CFLAGS := $(SYSTEM_PROGRAM_CFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,apps_items_neutral,apps/items,neutral))

# apps/sysload
apps_sysload_NEW_SOURCES = $(filter-out src/apps/sysload/sysload.c,$(call component-sources,apps/sysload))
apps_sysload_neutral_INPUTS := \
  src/apps/sysload/sysload.c
apps_sysload_neutral_SOURCES = $(apps_sysload_neutral_INPUTS) $(apps_sysload_NEW_SOURCES)
apps_sysload_neutral_CFLAGS := $(SYSTEM_PROGRAM_CFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,apps_sysload_neutral,apps/sysload,neutral))

# apps/what
apps_what_NEW_SOURCES = $(filter-out src/apps/what/what.c,$(call component-sources,apps/what))
apps_what_neutral_INPUTS := \
  src/apps/what/what.c
apps_what_neutral_SOURCES = $(apps_what_neutral_INPUTS) $(apps_what_NEW_SOURCES)
apps_what_neutral_CFLAGS := $(SYSTEM_PROGRAM_CFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,apps_what_neutral,apps/what,neutral))

# libs/swi
libs_swi_NEW_SOURCES = $(filter-out src/libs/swi/DeleteItem.s src/libs/swi/OpenItem.s src/libs/swi/SendIO.s src/libs/swi/Superbcopy.s src/libs/swi/kprintf.s,$(call component-sources,libs/swi))
libs_swi_neutral_INPUTS := \
  src/libs/swi/SendIO.s \
  src/libs/swi/DeleteItem.s \
  src/libs/swi/OpenItem.s \
  src/libs/swi/kprintf.s \
  src/libs/swi/Superbcopy.s
libs_swi_neutral_SOURCES = $(libs_swi_neutral_INPUTS) $(libs_swi_NEW_SOURCES)
libs_swi_neutral_ASFLAGS := $(LIB_SWI_ASFLAGS_COMMON)
$(eval $(call COMPONENT_TEMPLATE,libs_swi_neutral,libs/swi,neutral))

# Ordered archive members.
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/audio.lib,$(call objects,libs/audio,neutral,builddate.c) $(call objects,libs/audio,boot,audio_lib.c) $(foreach source,$(libs_audio_NEW_SOURCES),$(call object,libs/audio,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/audio.lib,$(call objects,libs/audio,neutral,builddate.c) $(call objects,libs/audio,developer,audio_lib.c) $(foreach source,$(libs_audio_NEW_SOURCES),$(call object,libs/audio,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/audio.lib,$(call objects,libs/audio,neutral,builddate.c) $(call objects,libs/audio,runtime,audio_lib.c) $(foreach source,$(libs_audio_NEW_SOURCES),$(call object,libs/audio,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/clib.lib,$(call objects,libs/clib,neutral,builddate.c allocvectors.s FindMSB.s FindLSB.s changebits.s getpsr.s kbvectors.s rangerand.s samplesystemtimetv.s sdiv.s sdiv10.s sdivtest.s setjmp.s swap.s udiv.s udiv10.s fastfill.s w64copy.s w64zero.s addtimes.c atoi.c autosize.c availMem.c bcopy.c bsearch.c bzero.c calloc.c cfree.c chval.c comparetimes.c CountBits.c createBufferedMsg.c createDev.c createDrvr.c createFIRQ.c createIOReq.c createitemva.c createMsg.c createMsgPort.c createSema4.c createsizeditemva.c createSizedMsg.c createSmallMsg.c createThread.c createtimerio.c createUniqueMsgPort.c createUniqueSema4.c ctype.c deletetimerio.c doio.c dov.c dumpnode.c dumptaglist.c errno.c fclose.c fgetc.c filbuf.c findandopenitem.c findandopenitemva.c finditem.c finditemva.c findnodefromhead.c findnodefromtail.c findversioneditem.c fopen.c fputs.c fread.c free.c fseek.c ftell.c fwrite.c getnodecount.c getnodeposfromhead.c getnodeposfromtail.c gettagarg.c insertnodeafter.c insertnodebefore.c isuser.c malloc.c memchr.c memcmp.c memmove.c nofpdisplay.c noop.c panic.c perror.c printf.c qsort.c rand.c readMsg.c realloc.c remove.c scanf.c sprintf.c stdlib.c strcasecmp.c strcat.c strchr.c strcmp.c strcpy.c strcspn.c strerror.c strlen.c strncasecmp.c strncat.c strncmp.c strncpy.c strpbrk.c strrchr.c strspn.c strstr.c strtok.c strtol.c strtoul.c subtimes.c syserr.c system.c tmpfile.c typeofmem.c ungetc.c vector10.c vector13.c vector14.c vector17.c vector19.c vector1.c vector20.c vector21.c vector22.c vector2.c vector38.c vector39.c vector3.c vector44.c vector45.c vector4.c vector5.c vector6.c vector9.c version.c vprintf.c vsprintf.c waittime.c waituntil.c) $(call objects,libs/clib,boot,prterr.c) $(foreach source,$(libs_clib_NEW_SOURCES),$(call object,libs/clib,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/clib.lib,$(call objects,libs/clib,neutral,builddate.c allocvectors.s FindMSB.s FindLSB.s changebits.s getpsr.s kbvectors.s rangerand.s samplesystemtimetv.s sdiv.s sdiv10.s sdivtest.s setjmp.s swap.s udiv.s udiv10.s fastfill.s w64copy.s w64zero.s addtimes.c atoi.c autosize.c availMem.c bcopy.c bsearch.c bzero.c calloc.c cfree.c chval.c comparetimes.c CountBits.c createBufferedMsg.c createDev.c createDrvr.c createFIRQ.c createIOReq.c createitemva.c createMsg.c createMsgPort.c createSema4.c createsizeditemva.c createSizedMsg.c createSmallMsg.c createThread.c createtimerio.c createUniqueMsgPort.c createUniqueSema4.c ctype.c deletetimerio.c doio.c dov.c dumpnode.c dumptaglist.c errno.c fclose.c fgetc.c filbuf.c findandopenitem.c findandopenitemva.c finditem.c finditemva.c findnodefromhead.c findnodefromtail.c findversioneditem.c fopen.c fputs.c fread.c free.c fseek.c ftell.c fwrite.c getnodecount.c getnodeposfromhead.c getnodeposfromtail.c gettagarg.c insertnodeafter.c insertnodebefore.c isuser.c malloc.c memchr.c memcmp.c memmove.c nofpdisplay.c noop.c panic.c perror.c printf.c qsort.c rand.c readMsg.c realloc.c remove.c scanf.c sprintf.c stdlib.c strcasecmp.c strcat.c strchr.c strcmp.c strcpy.c strcspn.c strerror.c strlen.c strncasecmp.c strncat.c strncmp.c strncpy.c strpbrk.c strrchr.c strspn.c strstr.c strtok.c strtol.c strtoul.c subtimes.c syserr.c system.c tmpfile.c typeofmem.c ungetc.c vector10.c vector13.c vector14.c vector17.c vector19.c vector1.c vector20.c vector21.c vector22.c vector2.c vector38.c vector39.c vector3.c vector44.c vector45.c vector4.c vector5.c vector6.c vector9.c version.c vprintf.c vsprintf.c waittime.c waituntil.c) $(call objects,libs/clib,developer,prterr.c) $(foreach source,$(libs_clib_NEW_SOURCES),$(call object,libs/clib,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/clib.lib,$(call objects,libs/clib,neutral,builddate.c allocvectors.s FindMSB.s FindLSB.s changebits.s getpsr.s kbvectors.s rangerand.s samplesystemtimetv.s sdiv.s sdiv10.s sdivtest.s setjmp.s swap.s udiv.s udiv10.s fastfill.s w64copy.s w64zero.s addtimes.c atoi.c autosize.c availMem.c bcopy.c bsearch.c bzero.c calloc.c cfree.c chval.c comparetimes.c CountBits.c createBufferedMsg.c createDev.c createDrvr.c createFIRQ.c createIOReq.c createitemva.c createMsg.c createMsgPort.c createSema4.c createsizeditemva.c createSizedMsg.c createSmallMsg.c createThread.c createtimerio.c createUniqueMsgPort.c createUniqueSema4.c ctype.c deletetimerio.c doio.c dov.c dumpnode.c dumptaglist.c errno.c fclose.c fgetc.c filbuf.c findandopenitem.c findandopenitemva.c finditem.c finditemva.c findnodefromhead.c findnodefromtail.c findversioneditem.c fopen.c fputs.c fread.c free.c fseek.c ftell.c fwrite.c getnodecount.c getnodeposfromhead.c getnodeposfromtail.c gettagarg.c insertnodeafter.c insertnodebefore.c isuser.c malloc.c memchr.c memcmp.c memmove.c nofpdisplay.c noop.c panic.c perror.c printf.c qsort.c rand.c readMsg.c realloc.c remove.c scanf.c sprintf.c stdlib.c strcasecmp.c strcat.c strchr.c strcmp.c strcpy.c strcspn.c strerror.c strlen.c strncasecmp.c strncat.c strncmp.c strncpy.c strpbrk.c strrchr.c strspn.c strstr.c strtok.c strtol.c strtoul.c subtimes.c syserr.c system.c tmpfile.c typeofmem.c ungetc.c vector10.c vector13.c vector14.c vector17.c vector19.c vector1.c vector20.c vector21.c vector22.c vector2.c vector38.c vector39.c vector3.c vector44.c vector45.c vector4.c vector5.c vector6.c vector9.c version.c vprintf.c vsprintf.c waittime.c waituntil.c) $(call objects,libs/clib,runtime,prterr.c) $(foreach source,$(libs_clib_NEW_SOURCES),$(call object,libs/clib,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/dipir/clib.lib,$(call objects,libs/clib,dipir-neutral,builddate.c allocvectors.s FindMSB.s FindLSB.s changebits.s getpsr.s kbvectors.s rangerand.s samplesystemtimetv.s sdiv.s sdiv10.s sdivtest.s setjmp.s swap.s udiv.s udiv10.s fastfill.s w64copy.s w64zero.s addtimes.c atoi.c autosize.c availMem.c bcopy.c bsearch.c bzero.c calloc.c cfree.c chval.c comparetimes.c CountBits.c createBufferedMsg.c createDev.c createDrvr.c createFIRQ.c createIOReq.c createitemva.c createMsg.c createMsgPort.c createSema4.c createsizeditemva.c createSizedMsg.c createSmallMsg.c createThread.c createtimerio.c createUniqueMsgPort.c createUniqueSema4.c ctype.c deletetimerio.c doio.c dov.c dumpnode.c dumptaglist.c errno.c fclose.c fgetc.c filbuf.c findandopenitem.c findandopenitemva.c finditem.c finditemva.c findnodefromhead.c findnodefromtail.c findversioneditem.c fopen.c fputs.c fread.c free.c fseek.c ftell.c fwrite.c getnodecount.c getnodeposfromhead.c getnodeposfromtail.c gettagarg.c insertnodeafter.c insertnodebefore.c isuser.c malloc.c memchr.c memcmp.c memmove.c nofpdisplay.c noop.c panic.c perror.c printf.c qsort.c rand.c readMsg.c realloc.c remove.c scanf.c sprintf.c stdlib.c strcasecmp.c strcat.c strchr.c strcmp.c strcpy.c strcspn.c strerror.c strlen.c strncasecmp.c strncat.c strncmp.c strncpy.c strpbrk.c strrchr.c strspn.c strstr.c strtok.c strtol.c strtoul.c subtimes.c syserr.c system.c tmpfile.c typeofmem.c ungetc.c vector10.c vector13.c vector14.c vector17.c vector19.c vector1.c vector20.c vector21.c vector22.c vector2.c vector38.c vector39.c vector3.c vector44.c vector45.c vector4.c vector5.c vector6.c vector9.c version.c vprintf.c vsprintf.c waittime.c waituntil.c) $(call objects,libs/clib,dipir-boot,prterr.c) $(foreach source,$(libs_clib_NEW_SOURCES),$(call object,libs/clib,dipir-boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/compression.lib,$(call objects,libs/compression,neutral,builddate.c) $(call objects,libs/compression,developer,closefolio.c createcompressor.c createdecompressor.c deletecompressor.c deletedecompressor.c feedcompressor.c feeddecompressor.c getcompressorworkbuffersize.c getdecompressorworkbuffersize.c openfolio.c compress.c decompress.c createcompressorva.c createdecompressorva.c getcompressorworkbuffersizeva.c getdecompressorworkbuffersizeva.c) $(foreach source,$(libs_compression_NEW_SOURCES),$(call object,libs/compression,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/compression.lib,$(call objects,libs/compression,neutral,builddate.c) $(call objects,libs/compression,runtime,closefolio.c createcompressor.c createdecompressor.c deletecompressor.c deletedecompressor.c feedcompressor.c feeddecompressor.c getcompressorworkbuffersize.c getdecompressorworkbuffersize.c openfolio.c compress.c decompress.c createcompressorva.c createdecompressorva.c getcompressorworkbuffersizeva.c getdecompressorworkbuffersizeva.c) $(foreach source,$(libs_compression_NEW_SOURCES),$(call object,libs/compression,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/cpluslib.lib,$(call objects,libs/cpluslib,neutral,builddate.c cplusruntime.c) $(foreach source,$(libs_cpluslib_NEW_SOURCES),$(call object,libs/cpluslib,neutral,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/filesystem.lib,$(call objects,libs/filesystem,neutral,builddate.c) $(call objects,libs/filesystem,boot,closedirectory.c closediskstream.c closefolio.c executeassubroutine.c executeasthread.c getfilefolio.c initfilefolioglue.c loadcode.c loadprogram.c loadprogramprio.c opendirectoryitem.c opendirectorypath.c opendiskstream.c openfolio.c readdirectory.c readdiskstream.c seekdiskstream.c unloadcode.c) $(foreach source,$(libs_filesystem_NEW_SOURCES),$(call object,libs/filesystem,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/filesystem.lib,$(call objects,libs/filesystem,neutral,builddate.c) $(call objects,libs/filesystem,developer,closedirectory.c closediskstream.c closefolio.c executeassubroutine.c executeasthread.c getfilefolio.c initfilefolioglue.c loadcode.c loadprogram.c loadprogramprio.c opendirectoryitem.c opendirectorypath.c opendiskstream.c openfolio.c readdirectory.c readdiskstream.c seekdiskstream.c unloadcode.c) $(foreach source,$(libs_filesystem_NEW_SOURCES),$(call object,libs/filesystem,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/filesystem.lib,$(call objects,libs/filesystem,neutral,builddate.c) $(call objects,libs/filesystem,runtime,closedirectory.c closediskstream.c closefolio.c executeassubroutine.c executeasthread.c getfilefolio.c initfilefolioglue.c loadcode.c loadprogram.c loadprogramprio.c opendirectoryitem.c opendirectorypath.c opendiskstream.c openfolio.c readdirectory.c readdiskstream.c seekdiskstream.c unloadcode.c) $(foreach source,$(libs_filesystem_NEW_SOURCES),$(call object,libs/filesystem,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/graphics.lib,$(call objects,libs/graphics,neutral,builddate.c) $(call objects,libs/graphics,boot,addscreengroup.c clonevram.c clonevramdefer.c closefolio.c copyvram.c copyvramdefer.c createscreengroup.c createbitmapva.c createvdlva.c deletescreengroup.c disablehavg.c disablevavg.c displayoverlay.c displayscreen.c drawcels.c drawchar.c drawscreencels.c drawtext16.c drawtext8.c drawto.c enablehavg.c enablevavg.c fillrect.c getcurrentfont.c getfirstdisplayinfo.c getpixeladdress.c getvblattrs.c getvblioreq.c getvramioreq.c mapcel.c modifyvdl.c moveto.c openfolio.c querygraphics.c querygraphicslist.c readclutcolor.c readpixel.c removescreengroup.c resetcurrentfont.c resetreadaddress.c resetscreencolors.c setbgpen.c setcecontrol.c setcewatchdog.c setclipheight.c setcliporigin.c setclipwidth.c setcurrentfontccb.c setfgpen.c setreadaddress.c setscreencolor.c setscreencolors.c setvblattrs.c setvdl.c setvram.c setvramdefer.c submitvdl.c waitvbl.c waitvbldefer.c writepixel.c fastmapcel.s supergrafdo.s supervectors.s) $(foreach source,$(libs_graphics_NEW_SOURCES),$(call object,libs/graphics,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/graphics.lib,$(call objects,libs/graphics,neutral,builddate.c) $(call objects,libs/graphics,developer,addscreengroup.c clonevram.c clonevramdefer.c closefolio.c copyvram.c copyvramdefer.c createscreengroup.c createbitmapva.c createvdlva.c deletescreengroup.c disablehavg.c disablevavg.c displayoverlay.c displayscreen.c drawcels.c drawchar.c drawscreencels.c drawtext16.c drawtext8.c drawto.c enablehavg.c enablevavg.c fillrect.c getcurrentfont.c getfirstdisplayinfo.c getpixeladdress.c getvblattrs.c getvblioreq.c getvramioreq.c mapcel.c modifyvdl.c moveto.c openfolio.c querygraphics.c querygraphicslist.c readclutcolor.c readpixel.c removescreengroup.c resetcurrentfont.c resetreadaddress.c resetscreencolors.c setbgpen.c setcecontrol.c setcewatchdog.c setclipheight.c setcliporigin.c setclipwidth.c setcurrentfontccb.c setfgpen.c setreadaddress.c setscreencolor.c setscreencolors.c setvblattrs.c setvdl.c setvram.c setvramdefer.c submitvdl.c waitvbl.c waitvbldefer.c writepixel.c fastmapcel.s supergrafdo.s supervectors.s) $(foreach source,$(libs_graphics_NEW_SOURCES),$(call object,libs/graphics,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/graphics.lib,$(call objects,libs/graphics,neutral,builddate.c) $(call objects,libs/graphics,runtime,addscreengroup.c clonevram.c clonevramdefer.c closefolio.c copyvram.c copyvramdefer.c createscreengroup.c createbitmapva.c createvdlva.c deletescreengroup.c disablehavg.c disablevavg.c displayoverlay.c displayscreen.c drawcels.c drawchar.c drawscreencels.c drawtext16.c drawtext8.c drawto.c enablehavg.c enablevavg.c fillrect.c getcurrentfont.c getfirstdisplayinfo.c getpixeladdress.c getvblattrs.c getvblioreq.c getvramioreq.c mapcel.c modifyvdl.c moveto.c openfolio.c querygraphics.c querygraphicslist.c readclutcolor.c readpixel.c removescreengroup.c resetcurrentfont.c resetreadaddress.c resetscreencolors.c setbgpen.c setcecontrol.c setcewatchdog.c setclipheight.c setcliporigin.c setclipwidth.c setcurrentfontccb.c setfgpen.c setreadaddress.c setscreencolor.c setscreencolors.c setvblattrs.c setvdl.c setvram.c setvramdefer.c submitvdl.c waitvbl.c waitvbldefer.c writepixel.c fastmapcel.s supergrafdo.s supervectors.s) $(foreach source,$(libs_graphics_NEW_SOURCES),$(call object,libs/graphics,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/input.lib,$(call objects,libs/input,neutral,libbuilddate.c) $(call objects,libs/input,boot,EventUtility.c) $(foreach source,$(libs_input_NEW_SOURCES),$(call object,libs/input,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/input.lib,$(call objects,libs/input,neutral,libbuilddate.c) $(call objects,libs/input,developer,EventUtility.c) $(foreach source,$(libs_input_NEW_SOURCES),$(call object,libs/input,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/input.lib,$(call objects,libs/input,neutral,libbuilddate.c) $(call objects,libs/input,runtime,EventUtility.c) $(foreach source,$(libs_input_NEW_SOURCES),$(call object,libs/input,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/international.lib,$(call objects,libs/international,neutral,builddate.c) $(call objects,libs/international,developer,closefolio.c comparestrings.c convertstring.c formatdate.c formatnumber.c getcharattrs.c openfolio.c transliteratestring.c) $(foreach source,$(libs_international_NEW_SOURCES),$(call object,libs/international,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/international.lib,$(call objects,libs/international,neutral,builddate.c) $(call objects,libs/international,runtime,closefolio.c comparestrings.c convertstring.c formatdate.c formatnumber.c getcharattrs.c openfolio.c transliteratestring.c) $(foreach source,$(libs_international_NEW_SOURCES),$(call object,libs/international,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/jstring.lib,$(call objects,libs/jstring,neutral,builddate.c) $(call objects,libs/jstring,developer,closefolio.c convertshiftjis2unicode.c convertascii2shiftjis.c convertfullkana2halfkana.c convertfullkana2hiragana.c convertfullkana2romaji.c converthalfkana2fullkana.c converthalfkana2hiragana.c converthalfkana2romaji.c converthiragana2fullkana.c converthiragana2halfkana.c converthiragana2romaji.c convertromaji2fullkana.c convertromaji2halfkana.c convertromaji2hiragana.c convertshiftjis2ascii.c convertunicode2shiftjis.c openfolio.c) $(foreach source,$(libs_jstring_NEW_SOURCES),$(call object,libs/jstring,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/jstring.lib,$(call objects,libs/jstring,neutral,builddate.c) $(call objects,libs/jstring,runtime,closefolio.c convertshiftjis2unicode.c convertascii2shiftjis.c convertfullkana2halfkana.c convertfullkana2hiragana.c convertfullkana2romaji.c converthalfkana2fullkana.c converthalfkana2hiragana.c converthalfkana2romaji.c converthiragana2fullkana.c converthiragana2halfkana.c converthiragana2romaji.c convertromaji2fullkana.c convertromaji2halfkana.c convertromaji2hiragana.c convertshiftjis2ascii.c convertunicode2shiftjis.c openfolio.c) $(foreach source,$(libs_jstring_NEW_SOURCES),$(call object,libs/jstring,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/lib3do.lib,$(call objects,libs/lib3do/AnimUtils,developer,DrawAnimCel.c GetAnimCel.c LoadAnim.c ParseAnim.c) $(call objects,libs/lib3do/CelUtils,developer,CenterPoint.c CenterRect.c CenterRectCelFPoint.c CenterRectCelIPoint.c CenterRectCelRect.c ChainCels.c CloneCel.c CreateBackdropCel.c CreateCel.c CreateLRFormCel.c CreateSubrectCel.c CrossFadeCels.c DeleteCelMagic.c GetCelBufferSize.c InitCel.c InterUnionRect.c LinkCel.c LoadCel.c MapCelToPoint.c MapCelToQuad.c MapCelToRect.c OffsetCel.c OffsetInsetRect.c ParseCel.c PointConversions.c RectConversions.c RectFromCel.c RenderCelPixel.c) $(call objects,libs/lib3do/DisplayUtils,developer,ClearBitmap.c CreateBasicDisplay.c DrawImage.c FadeFromBlack.c FadeToBlack.c LoadImage.c) $(call objects,libs/lib3do/IOUtils,developer,AsyncLoadFile.c BlockFile.c GetFileSize.c LoadFile.c ReadFile.c SaveFile.c WriteMacFile.c) $(call objects,libs/lib3do/MiscUtils,developer,Debug3DO.c GetChunk.c MSEvents.c UMemory.c) $(call objects,libs/lib3do/TextLib,developer,FontBlit3To8_.s FontBlit5To8_.s FontLib.c TextLib.c taTextLib.c) $(call objects,libs/lib3do/TimerUtils,developer,TimerServicesAPI.c TimerServicesAPIU.c TimerServicesAPIV.c TimerServicesThread.c TimerUtilsGetIOReq.c TimerUtilsGetTime.c TimerUtilsSleep.c) $(foreach source,$(libs_lib3do_AnimUtils_NEW_SOURCES),$(call object,libs/lib3do/AnimUtils,developer,$(source))) $(foreach source,$(libs_lib3do_CelUtils_NEW_SOURCES),$(call object,libs/lib3do/CelUtils,developer,$(source))) $(foreach source,$(libs_lib3do_DisplayUtils_NEW_SOURCES),$(call object,libs/lib3do/DisplayUtils,developer,$(source))) $(foreach source,$(libs_lib3do_IOUtils_NEW_SOURCES),$(call object,libs/lib3do/IOUtils,developer,$(source))) $(foreach source,$(libs_lib3do_MiscUtils_NEW_SOURCES),$(call object,libs/lib3do/MiscUtils,developer,$(source))) $(foreach source,$(libs_lib3do_TextLib_NEW_SOURCES),$(call object,libs/lib3do/TextLib,developer,$(source))) $(foreach source,$(libs_lib3do_TimerUtils_NEW_SOURCES),$(call object,libs/lib3do/TimerUtils,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/lib3do.lib,$(call objects,libs/lib3do/AnimUtils,runtime,DrawAnimCel.c GetAnimCel.c LoadAnim.c ParseAnim.c) $(call objects,libs/lib3do/CelUtils,runtime,CenterPoint.c CenterRect.c CenterRectCelFPoint.c CenterRectCelIPoint.c CenterRectCelRect.c ChainCels.c CloneCel.c CreateBackdropCel.c CreateCel.c CreateLRFormCel.c CreateSubrectCel.c CrossFadeCels.c DeleteCelMagic.c GetCelBufferSize.c InitCel.c InterUnionRect.c LinkCel.c LoadCel.c MapCelToPoint.c MapCelToQuad.c MapCelToRect.c OffsetCel.c OffsetInsetRect.c ParseCel.c PointConversions.c RectConversions.c RectFromCel.c RenderCelPixel.c) $(call objects,libs/lib3do/DisplayUtils,runtime,ClearBitmap.c CreateBasicDisplay.c DrawImage.c FadeFromBlack.c FadeToBlack.c LoadImage.c) $(call objects,libs/lib3do/IOUtils,runtime,AsyncLoadFile.c BlockFile.c GetFileSize.c LoadFile.c ReadFile.c SaveFile.c WriteMacFile.c) $(call objects,libs/lib3do/MiscUtils,runtime,Debug3DO.c GetChunk.c MSEvents.c UMemory.c) $(call objects,libs/lib3do/TextLib,runtime,FontBlit3To8_.s FontBlit5To8_.s FontLib.c TextLib.c taTextLib.c) $(call objects,libs/lib3do/TimerUtils,runtime,TimerServicesAPI.c TimerServicesAPIU.c TimerServicesAPIV.c TimerServicesThread.c TimerUtilsGetIOReq.c TimerUtilsGetTime.c TimerUtilsSleep.c) $(foreach source,$(libs_lib3do_AnimUtils_NEW_SOURCES),$(call object,libs/lib3do/AnimUtils,runtime,$(source))) $(foreach source,$(libs_lib3do_CelUtils_NEW_SOURCES),$(call object,libs/lib3do/CelUtils,runtime,$(source))) $(foreach source,$(libs_lib3do_DisplayUtils_NEW_SOURCES),$(call object,libs/lib3do/DisplayUtils,runtime,$(source))) $(foreach source,$(libs_lib3do_IOUtils_NEW_SOURCES),$(call object,libs/lib3do/IOUtils,runtime,$(source))) $(foreach source,$(libs_lib3do_MiscUtils_NEW_SOURCES),$(call object,libs/lib3do/MiscUtils,runtime,$(source))) $(foreach source,$(libs_lib3do_TextLib_NEW_SOURCES),$(call object,libs/lib3do/TextLib,runtime,$(source))) $(foreach source,$(libs_lib3do_TimerUtils_NEW_SOURCES),$(call object,libs/lib3do/TimerUtils,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/memdebug.lib,$(call objects,libs/memdebug,neutral,builddate.c) $(call objects,libs/memdebug,developer,memdebug.c createthread.c errors.c autodocs.c allocvectors.s) $(foreach source,$(libs_memdebug_NEW_SOURCES),$(call object,libs/memdebug,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/memdebug.lib,$(call objects,libs/memdebug,neutral,builddate.c) $(call objects,libs/memdebug,runtime,memdebug.c createthread.c errors.c autodocs.c allocvectors.s) $(foreach source,$(libs_memdebug_NEW_SOURCES),$(call object,libs/memdebug,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/music.lib,$(call objects,libs/music,neutral,builddate.c) $(call objects,libs/music,boot,juggler.c score_mfloader.c score_pimaploader.c score.c midifile.c selectsampleplayer.c soundplayer.c soundplayer_file.c soundplayer_sample.c soundfile.c soundspooler.c sound3d.c iff_fs_tools.c flex_stream.c errors.c handy_tools.c) $(foreach source,$(libs_music_NEW_SOURCES),$(call object,libs/music,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/music.lib,$(call objects,libs/music,neutral,builddate.c) $(call objects,libs/music,developer,juggler.c score_mfloader.c score_pimaploader.c score.c midifile.c selectsampleplayer.c soundplayer.c soundplayer_file.c soundplayer_sample.c soundfile.c soundspooler.c sound3d.c iff_fs_tools.c flex_stream.c errors.c handy_tools.c) $(foreach source,$(libs_music_NEW_SOURCES),$(call object,libs/music,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/music.lib,$(call objects,libs/music,neutral,builddate.c) $(call objects,libs/music,runtime,juggler.c score_mfloader.c score_pimaploader.c score.c midifile.c selectsampleplayer.c soundplayer.c soundplayer_file.c soundplayer_sample.c soundfile.c soundspooler.c sound3d.c iff_fs_tools.c flex_stream.c errors.c handy_tools.c) $(foreach source,$(libs_music_NEW_SOURCES),$(call object,libs/music,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/obsoletelib3do.lib,$(call objects,libs/obsoletelib3do,developer,autodocs.c CenterCelOnScreen.c CenterRectf16.c ChangeInitialDir.c FadeInCel.c FadeOutCel.c FrameBufferToCel.c FreeBuffer.c LoadSoundEffect.c LoadSoundFX.c MakeNewCel.c MakeNewDupCCB.c MapP2Cel.c MoveCel.c OpenAudio.c OpenMacLink.c OpenSPORT.c PreMoveCel.c ReadControlPad.c SetCelScale.c SetChannel.c SetFadeInCel.c SetFadeOutCel.c SetMixer.c SetMixerChannel.c SetQuad.c SetRectf16.c ShutDown.c) $(foreach source,$(libs_obsoletelib3do_NEW_SOURCES),$(call object,libs/obsoletelib3do,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/obsoletelib3do.lib,$(call objects,libs/obsoletelib3do,runtime,autodocs.c CenterCelOnScreen.c CenterRectf16.c ChangeInitialDir.c FadeInCel.c FadeOutCel.c FrameBufferToCel.c FreeBuffer.c LoadSoundEffect.c LoadSoundFX.c MakeNewCel.c MakeNewDupCCB.c MapP2Cel.c MoveCel.c OpenAudio.c OpenMacLink.c OpenSPORT.c PreMoveCel.c ReadControlPad.c SetCelScale.c SetChannel.c SetFadeInCel.c SetFadeOutCel.c SetMixer.c SetMixerChannel.c SetQuad.c SetRectf16.c ShutDown.c) $(foreach source,$(libs_obsoletelib3do_NEW_SOURCES),$(call object,libs/obsoletelib3do,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/operamath.lib,$(call objects,libs/operamath,neutral,libbuilddate.c) $(call objects,libs/operamath,boot,atan2f16.c bigsintable.c operamath.c sinf32.c add64.s cmps64.s cmpu64.s divs32.s common/operamath/divs64.s divu32.s divu64.s mul64.s common/operamath/muls32_64.s mulsf30.s mulu32_64.s neg64.s not64.s sinf16.s sinf30.s softmath.s sqrt32.s sqrt64_32.s common/operamath/sqrtf16.s square64.s squaresf16.s squareuf16.s sub64.s) $(foreach source,$(libs_operamath_NEW_SOURCES),$(call object,libs/operamath,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/operamath.lib,$(call objects,libs/operamath,neutral,libbuilddate.c) $(call objects,libs/operamath,developer,atan2f16.c bigsintable.c operamath.c sinf32.c add64.s cmps64.s cmpu64.s divs32.s common/operamath/divs64.s divu32.s divu64.s mul64.s common/operamath/muls32_64.s mulsf30.s mulu32_64.s neg64.s not64.s sinf16.s sinf30.s softmath.s sqrt32.s sqrt64_32.s common/operamath/sqrtf16.s square64.s squaresf16.s squareuf16.s sub64.s) $(foreach source,$(libs_operamath_NEW_SOURCES),$(call object,libs/operamath,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/operamath.lib,$(call objects,libs/operamath,neutral,libbuilddate.c) $(call objects,libs/operamath,runtime,atan2f16.c bigsintable.c operamath.c sinf32.c add64.s cmps64.s cmpu64.s divs32.s common/operamath/divs64.s divu32.s divu64.s mul64.s common/operamath/muls32_64.s mulsf30.s mulu32_64.s neg64.s not64.s sinf16.s sinf30.s softmath.s sqrt32.s sqrt64_32.s common/operamath/sqrtf16.s square64.s squaresf16.s squareuf16.s sub64.s) $(foreach source,$(libs_operamath_NEW_SOURCES),$(call object,libs/operamath,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/output/swi.lib,$(call objects,libs/swi,neutral,SendIO.s DeleteItem.s OpenItem.s kprintf.s Superbcopy.s) $(foreach source,$(libs_swi_NEW_SOURCES),$(call object,libs/swi,neutral,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/boot/kernel.lib,$(call objects,libs/kernel,boot,superdo.s supervectors.s CreateItem.c createFIRQ.c createHLInt.c createIOReq.c finditem.c createSmallMsg.c createBufferedMsg.c createMsgPort.c createSema4.c createMsg.c createNamedItem.c usermodeserver.c) $(foreach source,$(libs_kernel_NEW_SOURCES),$(call object,libs/kernel,boot,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/developer/kernel.lib,$(call objects,libs/kernel,developer,superdo.s supervectors.s CreateItem.c createFIRQ.c createHLInt.c createIOReq.c finditem.c createSmallMsg.c createBufferedMsg.c createMsgPort.c createSema4.c createMsg.c createNamedItem.c usermodeserver.c) $(foreach source,$(libs_kernel_NEW_SOURCES),$(call object,libs/kernel,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/kernel.lib,$(call objects,libs/kernel,runtime,superdo.s supervectors.s CreateItem.c createFIRQ.c createHLInt.c createIOReq.c finditem.c createSmallMsg.c createBufferedMsg.c createMsgPort.c createSema4.c createMsg.c createNamedItem.c usermodeserver.c) $(foreach source,$(libs_kernel_NEW_SOURCES),$(call object,libs/kernel,runtime,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/developer/debugger.lib,$(call objects,libs/debugger,neutral,builddate.c) $(call objects,libs/debugger,developer,debuggerfoliolib.c) $(foreach source,$(libs_debugger_NEW_SOURCES),$(call object,libs/debugger,developer,$(source)))))
$(eval $(call ARCHIVE_TEMPLATE,build/internal/runtime/debugger.lib,$(call objects,libs/debugger,neutral,builddate.c) $(call objects,libs/debugger,runtime,debuggerfoliolib.c) $(foreach source,$(libs_debugger_NEW_SOURCES),$(call object,libs/debugger,runtime,$(source)))))

# Ordered executable inputs and link exceptions.
$(eval $(call LINK_TEMPLATE,build/obj/kernel/sherry/image.linked.aif,$(call objects,kernel/sherry,boot,aif_reloc.s startup.s) $(call objects,kernel/sherry,boot,acs.s getpsr.s sherry.s Video6.s CopyArgsToStack.s samplesystemtime.s main.c mem.c io.c item.c semaphore.c sendio.c drivers.c devices.c timer.c allocmem.c isuser.c pagemem.c task.c folio.c ports.c firq.c mmu.c exceptions.c signal.c printf.c vdl.c fence.c kernelgfx.c rsa.c tags.c syserr.c random.c stack.c otherdocs.c sysinfo.c gcio.c olio.c ssio.c zsio.c usermodeservices.c sysstate.c misc.s miscfuncs.c timezone.c) $(call objects,kernel/sherry,neutral,common/builddate.c) $(foreach source,$(kernel_sherry_NEW_SOURCES),$(call object,kernel/sherry,boot,$(source))),build/internal/boot/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/kernel/operator/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,kernel/operator,neutral,softreset.s read4bytes.s kernelcall.s sportxfer.s) $(call objects,kernel/operator,runtime,operator.c ramdevice.c timerdevice.c xbusdevice.c duckandcover.c sportdev.c eeprom.c lomac.c cdrom.c mac.c math64.c lccddriver.c CDROMDriver.c ControlPort.c putc.c fmv.c) $(call objects,kernel/operator,neutral,common/builddate.c) $(foreach source,$(kernel_operator_NEW_SOURCES),$(call object,kernel/operator,runtime,$(source))),build/internal/runtime/graphics.lib build/internal/runtime/kernel.lib build/internal/runtime/filesystem.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/kernel/filesystem/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,kernel/filesystem,boot,FileDaemonStartup.s ExecuteSubroutine.s FileFolio.c FileDriver.c MountFileSystem.c filesystemdefs.c OpenClose.c FileDaemon.c FileFolioMain.c MacFileSystem.c MySysErr.c LinkedMemFileSystem.c FileStream.c DirectoryAccess.c LoadFile.c BarfFileSystem.c autodocs.c) $(call objects,kernel/filesystem,neutral,common/builddate.c) $(foreach source,$(kernel_filesystem_NEW_SOURCES),$(call object,kernel/filesystem,boot,$(source))),build/internal/boot/filesystem.lib build/internal/boot/kernel.lib build/internal/boot/graphics.lib build/internal/boot/input.lib build/internal/boot/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/kernel/misc/image.linked.aif,$(call objects,kernel/misc,neutral,startup.s memcpyset.s list.s sdiv.s sdiv10.s udiv.s udiv10.s main.c initlist.c) $(foreach source,$(kernel_misc_NEW_SOURCES),$(call object,kernel/misc,neutral,$(source))),,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/kernel/dipir/image.linked.aif,$(call objects,kernel/dipir,dipir,cddipir.s rangerand.s dipirutils.c rand.c cdromdipir.c appdigest.c display.c) $(foreach source,$(kernel_dipir_NEW_SOURCES),$(call object,kernel/dipir,dipir,$(source))),build/internal/dipir/clib.lib,-AIF -R -B 0x0 -remove -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/folios/audio/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,folios/audio,runtime,audio_folio.c audio_instr.c audio_knob.c audio_samples.c audio_timer.c audio_probe.c audio_envelopes.c audio_attachments.c audio_tuning.c audio_misc.c audio_errors.c dspp_instr.c dspp_loader.c dspp_knobs.c dspp_touch.c dspp_duck.c dspp_touch_anvil.c dspp_touch_bulldog.c ConvertIEEEFP.c ezmem_tools.c table_alloc.c) $(call objects,folios/audio,neutral,common/builddate.c) $(foreach source,$(folios_audio_NEW_SOURCES),$(call object,folios/audio,runtime,$(source))),build/internal/runtime/music.lib build/internal/runtime/filesystem.lib build/internal/runtime/operamath.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/folios/graphics/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,folios/graphics,runtime,grafboot.c operator.c debug.c error.c firq.c intgraf.c render.c screen.c graftext.c text_deffont.c createscreengroup.c vdl.c setwatchdog.c kludge.c bitmap.c query.c overlay.c vblmgr.c) $(call objects,folios/graphics,neutral,common/builddate.c) $(foreach source,$(folios_graphics_NEW_SOURCES),$(call object,folios/graphics,runtime,$(source))),build/internal/runtime/kernel.lib build/internal/runtime/input.lib build/internal/runtime/filesystem.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/folios/operamath/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,folios/operamath,runtime,mathfolio_asm.s hardmath_asm.s divuf16.s divsf16.s muluf16.s mulsf16.s common/operamath/divs64.s common/operamath/muls32_64.s common/operamath/sqrtf16.s mathboot.c mathfolio.c hardmath.c autodocs.c) $(call objects,folios/operamath,neutral,common/builddate.c) $(foreach source,$(folios_operamath_NEW_SOURCES),$(call object,folios/operamath,runtime,$(source))),build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/folios/international/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,folios/international,runtime,international_folio.c formatdate.c formatnumber.c locales.c autodocs.c transliterate.c externalcode.c englishdriver.c usermodeserver.c utils.c) $(call objects,folios/international,neutral,common/builddate.c) $(foreach source,$(folios_international_NEW_SOURCES),$(call object,folios/international,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/jstring.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -u memcpy -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/folios/jstring/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,folios/jstring,runtime,jstring_folio.c jconversions.c tables.c autodocs.c) $(call objects,folios/jstring,neutral,common/builddate.c) $(foreach source,$(folios_jstring_NEW_SOURCES),$(call object,folios/jstring,runtime,$(source))),build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/folios/compression/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,folios/compression,runtime,compression_folio.c compress.c decompress.c autodocs.c addstring.c) $(call objects,folios/compression,neutral,common/builddate.c) $(foreach source,$(folios_compression_NEW_SOURCES),$(call object,folios/compression,runtime,$(source))),build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/folios/debugger/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,folios/debugger,developer,debuggerfolio.c debuggeruser.c switrace.c debuggerfolioasm.s) $(call objects,folios/debugger,neutral,common/builddate.c) $(foreach source,$(folios_debugger_NEW_SOURCES),$(call object,folios/debugger,developer,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/shell/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/shell,runtime,shell.c intcmds.c errors.c launchapp.c autodocs.c) $(call objects,apps/shell,neutral,common/builddate.c) $(foreach source,$(apps_shell_NEW_SOURCES),$(call object,apps/shell,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/graphics.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/tuners/access/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/tuners/access,runtime,AccessUtility.c AccessTwoButton.c AccessSave.c AccessText.c doaccess.c AccessDelete.c AccessFileGet.c DirectoryHelper.c FilesView.c AccessLoad.c) $(call objects,drivers/tuners/access,neutral,common/builddate.c) $(foreach source,$(drivers_tuners_access_NEW_SOURCES),$(call object,drivers/tuners/access,runtime,$(source))),build/internal/runtime/graphics.lib build/internal/runtime/input.lib build/internal/runtime/filesystem.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/eventbroker/image.linked.aif,$(call objects,startup,neutral,threadstartup.s) $(call objects,apps/eventbroker,runtime,RegisterGlue.s EventBroker.c ControlPadDriver.c DefaultDriver.c SplitterDriver.c DummyPutc.c autodocs.c) $(call objects,apps/eventbroker,neutral,common/builddate.c) $(foreach source,$(apps_eventbroker_NEW_SOURCES),$(call object,apps/eventbroker,runtime,$(source))),build/internal/runtime/input.lib build/internal/runtime/filesystem.lib build/internal/runtime/clib.lib build/internal/runtime/kernel.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/controlport/stick/image.linked.aif,$(call objects,drivers/controlport/stick,neutral,common/controlport/DriverletGlue.s StickDriver.c common/builddate.c) $(foreach source,$(drivers_controlport_stick_NEW_SOURCES),$(call object,drivers/controlport/stick,neutral,$(source))),build/output/input.lib build/output/filesystem.lib build/output/clib.lib build/internal/developer/kernel.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/controlport/glasses/image.linked.aif,$(call objects,drivers/controlport/glasses,neutral,common/controlport/DriverletGlue.s GlassesDriver.c common/builddate.c) $(foreach source,$(drivers_controlport_glasses_NEW_SOURCES),$(call object,drivers/controlport/glasses,neutral,$(source))),build/output/input.lib build/output/filesystem.lib build/output/clib.lib build/internal/developer/kernel.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/controlport/mouse/image.linked.aif,$(call objects,drivers/controlport/mouse,neutral,common/controlport/DriverletGlue.s MouseDriver.c common/builddate.c) $(foreach source,$(drivers_controlport_mouse_NEW_SOURCES),$(call object,drivers/controlport/mouse,neutral,$(source))),build/output/input.lib build/output/filesystem.lib build/output/clib.lib build/internal/developer/kernel.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/controlport/lightgun/image.linked.aif,$(call objects,drivers/controlport/lightgun,neutral,common/controlport/DriverletGlue.s LightGunRom.c common/builddate.c) $(foreach source,$(drivers_controlport_lightgun_NEW_SOURCES),$(call object,drivers/controlport/lightgun,neutral,$(source))),build/output/input.lib build/output/filesystem.lib build/output/clib.lib build/internal/developer/kernel.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/fr/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/fr,runtime,fr.c) $(call objects,drivers/languages/fr,neutral,common/builddate.c) $(foreach source,$(drivers_languages_fr_NEW_SOURCES),$(call object,drivers/languages/fr,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/it/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/it,runtime,it.c) $(call objects,drivers/languages/it,neutral,common/builddate.c) $(foreach source,$(drivers_languages_it_NEW_SOURCES),$(call object,drivers/languages/it,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/nl/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/nl,runtime,nl.c) $(call objects,drivers/languages/nl,neutral,common/builddate.c) $(foreach source,$(drivers_languages_nl_NEW_SOURCES),$(call object,drivers/languages/nl,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/de/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/de,runtime,de.c) $(call objects,drivers/languages/de,neutral,common/builddate.c) $(foreach source,$(drivers_languages_de_NEW_SOURCES),$(call object,drivers/languages/de,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/pt/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/pt,runtime,pt.c) $(call objects,drivers/languages/pt,neutral,common/builddate.c) $(foreach source,$(drivers_languages_pt_NEW_SOURCES),$(call object,drivers/languages/pt,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/da/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/da,runtime,da.c) $(call objects,drivers/languages/da,neutral,common/builddate.c) $(foreach source,$(drivers_languages_da_NEW_SOURCES),$(call object,drivers/languages/da,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/ja/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/ja,runtime,ja.c) $(call objects,drivers/languages/ja,neutral,common/builddate.c) $(foreach source,$(drivers_languages_ja_NEW_SOURCES),$(call object,drivers/languages/ja,runtime,$(source))),build/internal/runtime/international.lib build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/languages/es/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/languages/es,runtime,es.c) $(call objects,drivers/languages/es,neutral,common/builddate.c) $(foreach source,$(drivers_languages_es_NEW_SOURCES),$(call object,drivers/languages/es,runtime,$(source))),build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/devices/ns/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/devices/ns,runtime,nsio.c) $(call objects,drivers/devices/ns,neutral,common/builddate.c) $(foreach source,$(drivers_devices_ns_NEW_SOURCES),$(call object,drivers/devices/ns,runtime,$(source))),build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/drivers/devices/fmv/image.linked.aif,$(call objects,startup,neutral,subroutinestartup.s) $(call objects,drivers/devices/fmv,runtime,AV110.c CL450.c CL450Diags.c FMVAudioDriver.c FMVDriver.c FMVROM.c FMVVideoDriver.c Woody.c installFMVDriver.c) $(call objects,drivers/devices/fmv,neutral,common/builddate.c) $(foreach source,$(drivers_devices_fmv_NEW_SOURCES),$(call object,drivers/devices/fmv,runtime,$(source))),build/internal/runtime/audio.lib build/internal/runtime/filesystem.lib build/internal/runtime/kernel.lib build/internal/runtime/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/ls/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/ls,neutral,ls.c common/builddate.c) $(foreach source,$(apps_ls_NEW_SOURCES),$(call object,apps/ls,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/walker/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/walker,neutral,Walker.c common/builddate.c) $(foreach source,$(apps_walker_NEW_SOURCES),$(call object,apps/walker,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/type/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/type,neutral,type.c common/builddate.c) $(foreach source,$(apps_type_NEW_SOURCES),$(call object,apps/type,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/bangon/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/bangon,neutral,bangon.c common/builddate.c) $(foreach source,$(apps_bangon_NEW_SOURCES),$(call object,apps/bangon,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -u memcpy -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/certify/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/certify,neutral,certify.c common/builddate.c) $(foreach source,$(apps_certify_NEW_SOURCES),$(call object,apps/certify,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/cdrom/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/cdrom,neutral,cdrom.c common/builddate.c) $(foreach source,$(apps_cdrom_NEW_SOURCES),$(call object,apps/cdrom,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/fscheck/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/fscheck,neutral,fscheck.c common/builddate.c) $(foreach source,$(apps_fscheck_NEW_SOURCES),$(call object,apps/fscheck,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/lmadm/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/lmadm,neutral,lmadm.c common/builddate.c) $(foreach source,$(apps_lmadm_NEW_SOURCES),$(call object,apps/lmadm,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/lmdump/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/lmdump,neutral,lmdump.c common/builddate.c) $(foreach source,$(apps_lmdump_NEW_SOURCES),$(call object,apps/lmdump,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/delete/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/delete,neutral,delete.c common/builddate.c) $(foreach source,$(apps_delete_NEW_SOURCES),$(call object,apps/delete,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/copy/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/copy,neutral,copy.c common/builddate.c) $(foreach source,$(apps_copy_NEW_SOURCES),$(call object,apps/copy,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/dismount/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/dismount,neutral,dismount.c common/builddate.c) $(foreach source,$(apps_dismount_NEW_SOURCES),$(call object,apps/dismount,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/format/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/format,neutral,format.c common/builddate.c) $(foreach source,$(apps_format_NEW_SOURCES),$(call object,apps/format,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/mount/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/mount,neutral,mount.c common/builddate.c) $(foreach source,$(apps_mount_NEW_SOURCES),$(call object,apps/mount,neutral,$(source))),build/output/filesystem.lib build/internal/developer/kernel.lib build/output/graphics.lib build/output/input.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/eeprom/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/eeprom,neutral,eeprom.c) $(foreach source,$(apps_eeprom_NEW_SOURCES),$(call object,apps/eeprom,neutral,$(source))),build/output/filesystem.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/gdbug/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/gdbug,neutral,gdbug.c) $(foreach source,$(apps_gdbug_NEW_SOURCES),$(call object,apps/gdbug,neutral,$(source))),build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/items/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/items,neutral,items.c) $(foreach source,$(apps_items_NEW_SOURCES),$(call object,apps/items,neutral,$(source))),build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/sysload/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/sysload,neutral,sysload.c) $(foreach source,$(apps_sysload_NEW_SOURCES),$(call object,apps/sysload,neutral,$(source))),build/output/audio.lib build/output/graphics.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))
$(eval $(call LINK_TEMPLATE,build/obj/apps/what/image.linked.aif,$(call objects,startup,neutral,cstartup.s) $(call objects,apps/what,neutral,what.c) $(foreach source,$(apps_what_NEW_SOURCES),$(call object,apps/what,neutral,$(source))),build/internal/developer/kernel.lib build/output/clib.lib,-AIF -R -B 0x0 -nodebug -noscanlib -map -symbols))

# Direct tool transformations with explicit loader compatibility metadata.
$(eval $(call COPY_TEMPLATE,build/obj/includes/macros.i,src/include/libs/operamath/macros.i))
$(eval $(call COPY_TEMPLATE,build/obj/includes/registers.i,src/include/kernel/registers.i))
$(eval $(call COPY_TEMPLATE,build/obj/includes/operamath.i,src/include/libs/operamath/operamath.i))
$(eval $(call COPY_TEMPLATE,build/output/cstartup.o,build/obj/startup/cstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/boot/cstartup.o,build/obj/startup/cstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/developer/cstartup.o,build/obj/startup/cstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/runtime/cstartup.o,build/obj/startup/cstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/output/threadstartup.o,build/obj/startup/threadstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/boot/threadstartup.o,build/obj/startup/threadstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/developer/threadstartup.o,build/obj/startup/threadstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/runtime/threadstartup.o,build/obj/startup/threadstartup.s.o))
$(eval $(call COPY_TEMPLATE,build/output/subroutinestartup.o,build/obj/startup/subroutinestartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/boot/subroutinestartup.o,build/obj/startup/subroutinestartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/developer/subroutinestartup.o,build/obj/startup/subroutinestartup.s.o))
$(eval $(call COPY_TEMPLATE,build/internal/runtime/subroutinestartup.o,build/obj/startup/subroutinestartup.s.o))
$(eval $(call AIF_TEMPLATE,build/internal/boot/sherry.boot,build/obj/kernel/sherry/image.linked.aif,--subsystype=1 --type=4 --pri=0 --version=24 --revision=225 --flags=2 --osversion=0 --osrevision=0 --stack=8192 --freespace=0 --maxusecs=0 --name=Sherry --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/internal/runtime/operator.rom,build/obj/kernel/operator/image.linked.aif,--subsystype=1 --type=5 --pri=200 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=15000 --name=Operator --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/internal/boot/fs.boot,build/obj/kernel/filesystem/image.linked.aif,--subsystype=1 --type=5 --pri=210 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=FileSystem --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/internal/developer/misc,build/obj/kernel/misc/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=0 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=Misc --workspace=0,))
$(eval $(call DIPIR_TEMPLATE,build/internal/dipir/cddipir,build/obj/kernel/dipir/image.linked.aif))
$(eval $(call AIF_TEMPLATE,build/output/System/Folios/audio.privfolio,build/obj/folios/audio/image.linked.aif,--subsystype=1 --type=4 --pri=190 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=5000 --freespace=0 --maxusecs=0 --name=audio --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Folios/graphics.privfolio,build/obj/folios/graphics/image.linked.aif,--subsystype=1 --type=4 --pri=201 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=graphics --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Folios/operamath.privfolio,build/obj/folios/operamath/image.linked.aif,--subsystype=1 --type=4 --pri=201 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=operamath --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Folios/international.privfolio,build/obj/folios/international/image.linked.aif,--subsystype=1 --type=4 --pri=20 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=international --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Folios/jstring.folio,build/obj/folios/jstring/image.linked.aif,--subsystype=1 --type=4 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=jstring --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Folios/compression.folio,build/obj/folios/compression/image.linked.aif,--subsystype=1 --type=4 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=compression --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Folios/debugger.privfolio,build/obj/folios/debugger/image.linked.aif,--subsystype=1 --type=4 --pri=190 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=debugger --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Tasks/shell,build/obj/apps/shell/image.linked.aif,--subsystype=1 --type=5 --pri=100 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=3072 --freespace=0 --maxusecs=10000 --name=shell --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/tuners/access.tuner,build/obj/drivers/tuners/access/image.linked.aif,--subsystype=1 --type=5 --pri=100 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=3072 --freespace=0 --maxusecs=10000 --name=access.tuner --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Tasks/eventbroker,build/obj/apps/eventbroker/image.linked.aif,--subsystype=1 --type=5 --pri=199 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1200 --freespace=0 --maxusecs=0 --name=eventbroker --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/cport1.rom,build/obj/drivers/controlport/stick/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=0 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=cport1 --workspace=1073741824 --sign=3do,yes))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/cport41.rom,build/obj/drivers/controlport/glasses/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=0 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=cport41 --workspace=1073741824 --sign=3do,yes))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/cport49.rom,build/obj/drivers/controlport/mouse/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=0 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=cport49 --workspace=1073741824 --sign=3do,yes))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/cport4d.rom,build/obj/drivers/controlport/lightgun/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=0 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=cport4D --workspace=1073741824 --sign=3do,yes))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/fr.language,build/obj/drivers/languages/fr/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=fr.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/it.language,build/obj/drivers/languages/it/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=it.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/nl.language,build/obj/drivers/languages/nl/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=nl.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/de.language,build/obj/drivers/languages/de/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=de.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/pt.language,build/obj/drivers/languages/pt/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=pt.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/da.language,build/obj/drivers/languages/da/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=da.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/ja.language,build/obj/drivers/languages/ja/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=ja.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Drivers/languages/es.language,build/obj/drivers/languages/es/image.linked.aif,--subsystype=1 --type=5 --pri=20 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=1024 --freespace=0 --maxusecs=0 --name=es.language --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Devices/ns.privdevice,build/obj/drivers/devices/ns/image.linked.aif,--subsystype=1 --type=15 --pri=100 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=ns --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Devices/FMVVIDEODEVICE.PRIVDEVICE,build/obj/drivers/devices/fmv/image.linked.aif,--subsystype=1 --type=15 --pri=100 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=fmvvideodevice --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/ls,build/obj/apps/ls/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=ls --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/walker,build/obj/apps/walker/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=Walker --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/type,build/obj/apps/type/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=type --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/internal/developer/bangon,build/obj/apps/bangon/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=bangon --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/internal/developer/certify,build/obj/apps/certify/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=certify --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/internal/developer/cdrom,build/obj/apps/cdrom/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=cdrom --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/fscheck,build/obj/apps/fscheck/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=fscheck --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/lmadm,build/obj/apps/lmadm/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=24 --revision=225 --flags=2 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=lmadm --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/lmdump,build/obj/apps/lmdump/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=24 --revision=225 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=lmdump --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/delete,build/obj/apps/delete/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=delete --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/copy,build/obj/apps/copy/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=copy --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/dismount,build/obj/apps/dismount/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=dismount --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/format,build/obj/apps/format/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=format --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/mount,build/obj/apps/mount/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=mount --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/eeprom,build/obj/apps/eeprom/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=0 --freespace=0 --maxusecs=0 --name=eeprom --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/gdbug,build/obj/apps/gdbug/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=24 --osrevision=0 --stack=512 --freespace=0 --maxusecs=0 --name=gdbug --workspace=1073741824 --sign=3do,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/items,build/obj/apps/items/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=4096 --freespace=0 --maxusecs=0 --name=items --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/sysload,build/obj/apps/sysload/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=0 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=sysload --workspace=1073741824,))
$(eval $(call AIF_TEMPLATE,build/output/System/Programs/what,build/obj/apps/what/image.linked.aif,--subsystype=1 --type=5 --pri=0 --version=0 --revision=0 --flags=2 --osversion=24 --osrevision=0 --stack=2048 --freespace=0 --maxusecs=0 --name=what --workspace=1073741824 --sign=3do,))
$(eval $(call CONTAINER_TEMPLATE,build/output/System/Kernel/os_code,build/internal/boot/sherry.boot build/internal/runtime/operator.rom build/internal/boot/fs.boot,--segment 0x18000=build/internal/boot/sherry.boot --segment 0x28000=build/internal/runtime/operator.rom --segment 0x38000=build/internal/boot/fs.boot))
$(eval $(call CONTAINER_TEMPLATE,build/output/System/Kernel/misc_code,build/internal/developer/misc,--segment 0x14000=build/internal/developer/misc))
$(eval $(call BOOT_TEMPLATE,build/output/System/Kernel/boot_code,build/internal/dipir/cddipir))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/aiff/sinewave.aiff,assets/System/Audio/aiff/sinewave.aiff))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/add.dsp,assets/System/Audio/dsp/add.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/adpcmduck22s.dsp,assets/System/Audio/dsp/adpcmduck22s.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/adpcmhalfmono.dsp,assets/System/Audio/dsp/adpcmhalfmono.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/adpcmmono.dsp,assets/System/Audio/dsp/adpcmmono.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/adpcmvarmono.dsp,assets/System/Audio/dsp/adpcmvarmono.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/benchmark.dsp,assets/System/Audio/dsp/benchmark.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/dcsqxdhalfmono.dsp,assets/System/Audio/dsp/dcsqxdhalfmono.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/dcsqxdhalfstereo.dsp,assets/System/Audio/dsp/dcsqxdhalfstereo.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/dcsqxdmono.dsp,assets/System/Audio/dsp/dcsqxdmono.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/dcsqxdstereo.dsp,assets/System/Audio/dsp/dcsqxdstereo.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/dcsqxdvarmono.dsp,assets/System/Audio/dsp/dcsqxdvarmono.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/decodeadpcm.dsp,assets/System/Audio/dsp/decodeadpcm.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/deemphcd.dsp,assets/System/Audio/dsp/deemphcd.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/delay1tap.dsp,assets/System/Audio/dsp/delay1tap.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/delaymono.dsp,assets/System/Audio/dsp/delaymono.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/delaystereo.dsp,assets/System/Audio/dsp/delaystereo.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/directin.dsp,assets/System/Audio/dsp/directin.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/directout.dsp,assets/System/Audio/dsp/directout.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/envelope.dsp,assets/System/Audio/dsp/envelope.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/envfollower.dsp,assets/System/Audio/dsp/envfollower.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/ezflix225.dsp,assets/System/Audio/dsp/ezflix225.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/filterednoise.dsp,assets/System/Audio/dsp/filterednoise.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/fixedmono8.dsp,assets/System/Audio/dsp/fixedmono8.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/fixedmonosample.dsp,assets/System/Audio/dsp/fixedmonosample.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/fixedstereo16swap.dsp,assets/System/Audio/dsp/fixedstereo16swap.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/fixedstereo8.dsp,assets/System/Audio/dsp/fixedstereo8.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/fixedstereosample.dsp,assets/System/Audio/dsp/fixedstereosample.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/halfmono8.dsp,assets/System/Audio/dsp/halfmono8.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/halfmonosample.dsp,assets/System/Audio/dsp/halfmonosample.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/halfstereo8.dsp,assets/System/Audio/dsp/halfstereo8.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/halfstereosample.dsp,assets/System/Audio/dsp/halfstereosample.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/head.dsp,assets/System/Audio/dsp/head.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/impulse.dsp,assets/System/Audio/dsp/impulse.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/maximum.dsp,assets/System/Audio/dsp/maximum.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/minimum.dsp,assets/System/Audio/dsp/minimum.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/mixer12x2.dsp,assets/System/Audio/dsp/mixer12x2.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/mixer2x2.dsp,assets/System/Audio/dsp/mixer2x2.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/mixer4x2.dsp,assets/System/Audio/dsp/mixer4x2.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/mixer8x2.dsp,assets/System/Audio/dsp/mixer8x2.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/mixer8x2amp.dsp,assets/System/Audio/dsp/mixer8x2amp.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/monitor.dsp,assets/System/Audio/dsp/monitor.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/multiply.dsp,assets/System/Audio/dsp/multiply.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/noise.dsp,assets/System/Audio/dsp/noise.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/oscupdownfp.dsp,assets/System/Audio/dsp/oscupdownfp.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/probe.dsp,assets/System/Audio/dsp/probe.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/pulse.dsp,assets/System/Audio/dsp/pulse.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/pulse_lfo.dsp,assets/System/Audio/dsp/pulse_lfo.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/pulser.dsp,assets/System/Audio/dsp/pulser.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/randomhold.dsp,assets/System/Audio/dsp/randomhold.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/rednoise.dsp,assets/System/Audio/dsp/rednoise.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/romhead.dsp,assets/System/Audio/dsp/romhead.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/romtail.dsp,assets/System/Audio/dsp/romtail.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/sampler.dsp,assets/System/Audio/dsp/sampler.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/sampler3d.dsp,assets/System/Audio/dsp/sampler3d.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/samplerenv.dsp,assets/System/Audio/dsp/samplerenv.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/samplermod.dsp,assets/System/Audio/dsp/samplermod.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/sawenv.dsp,assets/System/Audio/dsp/sawenv.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/sawenvsvfenv.dsp,assets/System/Audio/dsp/sawenvsvfenv.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/sawfilterednoise.dsp,assets/System/Audio/dsp/sawfilterednoise.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/sawfilteredsaw.dsp,assets/System/Audio/dsp/sawfilteredsaw.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/sawtooth.dsp,assets/System/Audio/dsp/sawtooth.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/splitexec.dsp,assets/System/Audio/dsp/splitexec.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/square.dsp,assets/System/Audio/dsp/square.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/square_lfo.dsp,assets/System/Audio/dsp/square_lfo.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/submixer2x2.dsp,assets/System/Audio/dsp/submixer2x2.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/submixer4x2.dsp,assets/System/Audio/dsp/submixer4x2.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/submixer8x2.dsp,assets/System/Audio/dsp/submixer8x2.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/subtract.dsp,assets/System/Audio/dsp/subtract.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/svfilter.dsp,assets/System/Audio/dsp/svfilter.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/tail.dsp,assets/System/Audio/dsp/tail.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/tapoutput.dsp,assets/System/Audio/dsp/tapoutput.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/timesplus.dsp,assets/System/Audio/dsp/timesplus.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/triangle.dsp,assets/System/Audio/dsp/triangle.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/triangle_lfo.dsp,assets/System/Audio/dsp/triangle_lfo.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/varmono16.dsp,assets/System/Audio/dsp/varmono16.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/varmono8.dsp,assets/System/Audio/dsp/varmono8.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Audio/dsp/varmono8_s.dsp,assets/System/Audio/dsp/varmono8_s.dsp))
$(eval $(call COPY_TEMPLATE,build/output/System/Devices/FMV/CL45016Bit.UCode,assets/System/Devices/FMV/CL45016Bit.UCode))
$(eval $(call COPY_TEMPLATE,build/output/System/Devices/FMV/CL45024Bit.UCode,assets/System/Devices/FMV/CL45024Bit.UCode))
$(eval $(call COPY_TEMPLATE,build/output/System/Devices/FMV/CL450Boot.UCode,assets/System/Devices/FMV/CL450Boot.UCode))
$(eval $(call COPY_TEMPLATE,build/output/System/Folios/international/CountryDatabase,assets/System/Folios/international/CountryDatabase))
$(eval $(call COPY_TEMPLATE,build/output/System/Graphics/Fonts/Kanji16.4,assets/System/Graphics/Fonts/Kanji16.4))
$(eval $(call COPY_TEMPLATE,build/output/System/Scripts/startopera,assets/System/Scripts/startopera))
# The system and libs groups partition the registered targets by output path.
SDK_OUTPUTS := $(filter build/output/%.lib build/output/%.o,$(BUILD_TARGETS))
SYSTEM_OUTPUTS := $(filter build/output/System/%,$(BUILD_TARGETS))
libs: $(SDK_OUTPUTS)
system: $(SYSTEM_OUTPUTS)
bangon: build/internal/developer/bangon
certify: build/internal/developer/certify
cdrom: build/internal/developer/cdrom
# Order-only directories: all source/build arguments remain checkout-relative.
$(sort $(dir $(BUILD_TARGETS))):
	mkdir -p -- "$@"
# Missing depfiles are normal on a clean checkout; armcc emits their targets.
-include $(C_OBJECTS:.o=.d)