# 3DO Opera Portfolio OS

The 3DO Opera platform ran an OS called Portfolio.  Developed internally at
NTG/3DO by several of the same people who developed the operating system for
the Amiga computer, Portfolio takes many of its design cues from Amiga.
Indeed, Amiga programmers will find Portfolio quite familiar.  However,
Portfolio addresses many of the shortcomings levelled against Amiga, making
it quite advanced for the early 1990's, particularly when compared to
mystifyingly more popular operating systems such as MS-DOS.

Among other features, Portfolio provides:

  - Preemptive threading/multitasking,
  - User/supervisor separation
  - Memory protection (MMU/fences) and process separation,
  - Resource tracking -- memory and I/O resources are released when a
    process dies,
  - Asynchronous, high-level I/O system,
  - Shared libraries,
  - Dynamically loaded libraries and device drivers,
  - Message-based IPC,
  - Custom filesystem,
  - Extensible global error codes,
  - Input handling for joypads, joysticks, mice, and light gun.

Portfolio was created to ease development on the platform, but it also acted
as an abstraction to the hardware so that manufacturers had more flexibility
in their design and provide for compatibility with future systems (which
were designed but never released to retail).

On 2022-01-07 a snapshot of the Opera's Portfolio OS from 1995-02-10 was
uploaded to Archive.org by user
[EagleSoft](https://archive.org/details/@eaglesoft).

## What is This Repo?

This repo is a copy of the Portfolio OS source code which was released by
EagleSoft on 2022-01-07.  While I wasn't responsible for the release of the
Portfolio source code, I was in contact with the individual who did so prior
to release.  I also run the site [3DO Development Repo](https://3dodev.com),
and am the primary maintainer of the libretro 3DO emulator
[Opera](https://docs.libretro.com/library/opera).  This repo is, at the very
least, a GitHub hosted backup and reference, but may be a starting place for
future development.

The initial checkin represents a snapshot of the Opera source tree from
around 1995.  Code revision was managed internally at NTG using
[RCS](https://en.wikipedia.org/wiki/Revision_Control_System), but the RCS
history is not present here.

Portfolio is *vaguely* portable, as it was successfully ported to IBM's POWER
architecture ([PowerPC
602](https://en.wikipedia.org/wiki/PowerPC_600#PowerPC_602)) as part of the
development for M2.  However, that port does not appear here.

### The v3.0 focus: turn the snapshot into a supported Linux build

The historical tree builds only with 1995 build machinery: a recursive tree
of component `GNUmakefile`s driven by `GNUmakefile.master`, which expects an
`/opera/archive` mount and per-file RCS checkout to generate `.rev` files.
None of that survives.  The work in this repo replaces it with a single
`Makefile` that builds the whole operating system from the sources in this
repo, installs it into a real 3DO devkit, and verifies it by running that
devkit's own example applications.

The goal is a supported, repeatable build, not a new OS.  Guest behavior is
deliberately unchanged: no kernel algorithms, APIs, security checks,
scheduling or assembly optimizations were rewritten.  What changed is build
orchestration, host-tool portability, and artifact handling.  Where the
snapshot needed edits to compile at all, they are source-equivalent
portability fixes (declarations matching definitions, C89 declaration
placement, assembler syntax, include and flag corrections) and nothing else.

The public label `Portfolio OS v3.0 [REBUILT]` identifies the project's own
build string.  It is not a new loader ABI or module-version scheme: the
original loader compatibility bytes are retained, and the frozen module
versions stay at 24.225.

## What's in the Repository

The tree separates sources, preserved binary inputs and generated output.

```
Makefile               the whole build and install
src/                   production sources, organized by artifact type
  folios/<name>/       audio, graphics, compression, international, jstring,
                       operamath and debugger implementations
  libs/<name>/         client libraries and their boot/runtime/developer variants
  apps/<name>/         shell, eventbroker and individual System programs
  drivers/devices/     ns and FMV device drivers
  drivers/controlport/ stick, glasses, mouse and lightgun PodROM drivers
  drivers/languages/   one component per language
  drivers/tuners/      access tuner
  kernel/<component>/  sherry, operator, filesystem, misc and dipir boot components
  include/             shared headers and assembly includes, grouped by subsystem
  startup/             reusable application/thread/subroutine startup objects
  common/              shared build-stamp, operamath and control-port sources
  host/romify/         host-side PodROM wrapping tool
  host/fixzi/          host-side AIF zero-init-size stamper
  host/makeboot/       host-side boot container composer
assets/System/         the 84 preserved inputs
build/                 generated; ignored by git and removed by clean
  output/              the 145 installable files: System/ (127) + 15 archives + 3 objects
  obj/ internal/ host/ objects and depfiles, private link inputs, the host tool builds
```

`make` builds from `src/` alone: no source tree is downloaded, and no installed
ARM binary is ever used as a producer. The only SDK inputs are the tools listed
below.

`assets/System/` mirrors the installed tree and holds only inputs that cannot
be rebuilt from source and are therefore permitted as-is: 77 DSP instruments
for the 3DO's audio DSP, three CL450 UCode firmware images for video decoding,
`sinewave.aiff`, the `Kanji16.4` Japanese font, the `CountryDatabase`, and the
guest startup script `startopera`.  They are tracked as preserved inputs and
never regenerated.  The startup script is text rather than a blob, but it is
preserved the same way, because the snapshot contains no source for it; its
1995 copyright/confidentiality header comment was removed with the rest of
the snapshot's notice text (see the copyright purge).

The snapshot's build machinery (`GNUmakefile.master`, the per-component
`GNUmakefile`s) is gone: the Makefile above replaces it. Also removed is content
nothing read -- the release-staging tree and its generated makefiles, generated
API documentation, unused duplicate headers and assembly, and the former
top-level `src/examples/` tree. Unbuilt subsystem examples, tests, alternative
sources and snapshot notes have also been removed; Git history retains them.
The test surface is the devkit's own example applications.

Acceptance evidence gathered while the port was developed is not kept in the
repository, so nothing here asserts a verification the tree cannot show. The
sections below describe how to build, install and exercise the result.

## Linux source build

Source the intended 3do-devkit's `activate-env`, or write the devkit root to
a `.devkit-path` file in this repo, then run:

```sh
make check-tools
make install
```

The devkit must contain Linux `armcc`, `armasm`, `armlink`, and `armlib` in
`bin/compiler/linux`, and current `modbin` and `3dt` in `bin/tools/linux`.
modbin must support revision, structural debug stripping, workspace
selection, and AIF signing; 3dt must support `sign-file` and
`encrypt-file`. The boot containers are composed by the repo's own host
tool (`src/host/makeboot`), and the AIF zero-init size is stamped by
`src/host/fixzi`; modbin's compressor is not used. Build and install those
tools in their existing upstream projects with
`make install PREFIX="$TDO_DEVKIT_PATH"`. No source build downloads assets
or uses installed ARM binaries as fallback producers. Host prerequisites are
GNU make 4.3+, a C compiler, and standard Linux file utilities.

`all` builds the System overlay, 15 public archives and three startup objects;
`system` and `libs` select either group. `install` then copies them into the
sourced devkit. `help` and `clean` work without a sourced SDK, and `clean`
removes only generated `build/` output. Optional `bangon`, `certify` and `cdrom`
targets build developer programs that are not installed. There is no archive
deliverable and no private disc tree.

### What gets installed

Installation writes 145 artifacts derived from this repo's sources, replacing
the matching files in the sourced devkit:

- **43 ARM System destinations** — `Kernel/{os_code,misc_code,boot_code}`,
  seven folios, `shell` and `eventbroker`, sixteen System programs, the four
  control-port drivers, the eight language drivers, `access.tuner`, and the two
  device drivers (`ns.privdevice`, `FMVVIDEODEVICE.PRIVDEVICE`).
- **15 public archives** — `lib/3do/{audio,clib,compression,cpluslib,filesystem,graphics,input,international,jstring,lib3do,memdebug,music,obsoletelib3do,operamath,swi}.lib`.
- **Three startup objects** — `lib/3do/{cstartup,threadstartup,subroutinestartup}.o`. The removed `copyright.o` is gone from the install set (the stock object in an existing devkit survives install, which never deletes).
- **77 DSP instruments, three CL450 firmware images and four data files** —
  the preserved original assets listed above.

`os_code` is composed by the in-tree `makeboot` helper from the
source-built `sherry`, `operator` and `fs` images at their historical
load addresses; `misc_code` is a one-member container. Both are signed
with the 3DO key. `boot_code` is built from the DIPIR sources, signed with
the 3DO key, encrypted, then signed again, which is the layout the ROM
checks. Its header carries this release's version, 3.0 (stock Portfolio 2.5
discs carry 2.5): the disc packer copies that into the boot_code ROM tag,
and a ROM runs the disc dipir only when the tag is not older than its own
dipir. Control-port drivers are wrapped in their PodROM checksum
header by the in-tree `romify` helper.

### One Makefile, no second copy of the rules

The Makefile is the whole system. Component templates derive object paths from
source paths and apply shared compiler profiles with explicit per-file
exceptions. Source directories contain production inputs only; additional local
C and assembly files are discovered into the component's normal build variants.
New components need their variant, dependency and output declarations in the
Makefile. Archive members and executable inputs retain explicit ordering rather
than relying on wildcard ordering. Library variants share one source tree.

Objects, depfiles and linked images live directly in each subproject's build
directory, such as `build/obj/apps/ls/` or `build/obj/folios/audio/`. Shared
objects likewise live at the library's build root. Only distinct library and
startup builds retain variant subdirectories to prevent differently compiled
objects from overwriting each other; there is no `neutral/` directory.

Headers retain separate subsystem namespaces under `src/include/` so relocating
sources does not flatten colliding header names or change include precedence.
Templates collect output targets, from which directory rules and C depfile
names are derived. Internal links use public archives directly rather than
copying them to a second location.

Every product is published through a checked temporary file, and every rule
depends on the Makefile itself, so editing it rebuilds all declared products
requested by the selected targets. There is no separate build description to
keep in sync. Run `make clean` after changing toolchains or overriding
`HOSTCC` or `SOURCE_DATE_EPOCH`: make does not track changes to those values.

There is also no provenance checker. Earlier revisions verified each artifact's
sources, archive members and link inputs against a declaration file and gated
executable headers against metadata frozen from the shipped SDK; that machinery
was removed as unnecessary weight for a tree whose artifacts are compiled from
`src/` by these rules. What the build produces is what you get; there is no
separate record to keep in sync.

The public project label is `Portfolio OS v3.0 [REBUILT]`, not a new loader
ABI: original version bytes are retained. Build identity defaults to
`SOURCE_DATE_EPOCH=1789344000`; guest header times are zero and the guest
timezone remains 28800. `HOSTCC` and `SOURCE_DATE_EPOCH` can be overridden. The
vintage librarian embeds wall-clock archive timestamps, so whole `.lib` byte
reproducibility is not claimed.

`make install` copies `build/output/` into the sourced devkit: its `System/`
tree onto `takeme/System/`, and the 15 archives and three startup objects onto
`lib/3do/`. It writes those paths and nothing else, replacing whatever is
there. There is no backup and no uninstall; the devkit is itself a git
worktree, so reverting is `git checkout` and `git clean` in that tree.

Because `install` copies whatever is staged rather than a declared table,
it asserts the staged set first (127 System files, 18 SDK objects). A
removed or renamed artifact leaves its old output under `build/` -- make
never deletes a stale output -- so that case needs `make clean`.

## Installed example verification

Use the actual sourced devkit, not a copied SDK or a repacked private tree.
The same devkit you installed into must still be activated (its `activate-env`
sets `TDO_DEVKIT_PATH` and puts its tools first on `PATH`):

```sh
make -C "$TDO_DEVKIT_PATH" -B all NAME=portfolio-v3-examples
make -C "$TDO_DEVKIT_PATH" run NAME=portfolio-v3-examples
```

The rebuild is what tests the installed libraries: the devkit's examples link
against the archives and startup objects installed from this repo, so an ABI or
symbol regression shows up as a link or run failure. `-B` is required because
the example link rules do not list every external archive as a prerequisite.
The normal `run` target requires RetroArch.

For recorded verification, drive that same devkit-produced ISO with the Opera
test harness instead of repacking it:

```sh
"$OPERA_HARNESS" --core "$OPERA_CORE" --bios "$BIOS" \
  --title "$TDO_DEVKIT_PATH/iso/portfolio-v3-examples.iso" \
  --frames 36000 --option opera_random_seed=1 \
  --output-dir "$RUN_DIR" --work-dir "$RUN_DIR/work" \
  --audio "$RUN_DIR/audio.wav" --screenshot-every 300="$RUN_DIR/screens"
```

The harness is only the device runner and capture mechanism, not another test
application. Record the actual core, harness and BIOS identities with each run,
and do not modify the emulator to make a failure disappear. A completed frame
count is not a result; boot identity and working menu and application behavior
are.

### Scope

The example applications are the test surface. Use a clean emulator core: an
experimental core that hardcoded a VINT1 scanline and overrode framebuffer
pointers produced menu-return and Slide Show failures that do not occur on a
clean core, and no guest workaround for them is retained.

They do not cover physical peripherals -- the FMV card and the LightGun are not
exercised, and no hardware cadence or timing qualification was performed. AA
Player has no audio implementation of its own.
