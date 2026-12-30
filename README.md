# coyote-nix

Reusable Nix tooling for Coyote FPGA development.

This repository provides generic Coyote/Xilinx/Nix mechanics that can be shared by Coyote-based projects. Its library does not encode a deployment site's Xilinx installation path or vendor tool version policy; consuming projects must pass those values in from their site configuration. Only the ready-made [examples](#coyote-examples) use a site by default, through the flake's `site` input.

`coyote-nix` does not provide preconfigured Vivado/Vitis packages by itself. A consuming project must provide a Xilinx installation path via `xilinxShareRoot` when constructing tools or hardware builds.

## fpga-nix

coyote-nix builds on [fpga-nix](https://github.com/TUM-DSE/fpga-nix), the
vendor-neutral base layer. The Xilinx tool wrappers (`vivado`, `hw_server`,
`vitis_hls`, Bootgen, XSDB, the Arm R5 toolchain), JTAG programming,
`hot-reset` and `set-hugepages` come from fpga-nix; coyote-nix's `hot-reset`
runs fpga-nix's with the endpoint and rescan method from the board facts. `mkTools`
still exposes them under the same attribute names, and `program-cli` is a Coyote layer over
fpga-nix's `program-fpga`.

The flake supplies `fpga-nix.lib` to `mkTools`. Direct importers of `./lib` must
pass it as `fpgaNixLib`. Environment variables use fpga-nix's `FPGA_NIX_*`
names, and the older `COYOTE_NIX_*` names keep working.

## Shells and applications

`mkCoyoteShell` builds a Coyote shell, the static layer plus the dynamic layer
with a chosen set of services. `mkCoyoteApp` builds an application for it,
which yields only the vFPGA partial bitstreams. The shell is built once; each
further application costs only its own, much shorter build.

```nix
shell = coyote-nix.lib.mkCoyoteShell {
  inherit pkgs;
  site = doctor-cluster-xilinx.lib.mkXilinxContext { inherit pkgs system; };
  board = "u280";              # or "v80"
  services = {
    hostStreams = 2;           # EN_STRM, N_STRM_AXI (0 = off); default 1
    cardMemory = 1;            # EN_MEM, N_CARD_AXI (0 = off); default 0
    rdma = false;              # EN_RDMA
    tcp = false;               # EN_TCP
    sniffer = false;           # EN_SNIFFER, delivering to vFPGA 0
  };
  # Optional:
  static = "prebuilt";         # Coyote's static layer; "source" builds it (U280)
  floorplan = null;            # vFPGA floorplan; null uses the default
  optimize = false;            # BUILD_OPT
  strict = false;              # fail on validation failures
  cmakeFlags = [ ];            # other Coyote settings, such as clocks
};

app = coyote-nix.lib.mkCoyoteApp {
  inherit shell;
  name = "my-app";
  src = ./hw;                  # CMakeLists.txt and vfpga_top.svh sources
};
```

- **Loading:** program the shell's full bitstream once, then load
  applications into its vFPGAs. The shell's bitstream holds a placeholder
  application that loops host and card streams back.
- **Sharing:** the shell's build depends only on the board, the services, the
  options, the Coyote source and the site, so equal requests from different
  projects are the same derivation.
- **Settings:** an application takes all shell settings from the shell;
  Coyote imports them and overrides what its `CMakeLists.txt` sets. An
  application still has to drive or tie off exactly the interfaces its shell's
  services create.
- **Validation:** unknown services, networking on the V80 and service
  settings passed through `cmakeFlags` fail during evaluation.
- **Implementation validation:** routing and bitstream DRC failures remain
  validation failures. The generic `mkCoyoteShellPackage` and
  `mkCoyoteAppPackage` report timing failures in `metadata/validation.json`
  and warn by default; `implementation.enforceTiming = true` opts into timing
  rejection. `strict = true` makes any validation failure fatal.
- **One vFPGA:** shells have one vFPGA with one configuration, because
  coyote-nix's staged implementation builds no more. Requesting `vfpgas` or
  `configurations` above 1 fails during evaluation.
- **V80 routing:** Vivado 2025.1 segfaults when routing V80 designs with a
  reconfigurable partition on several threads, so V80 shell and application
  routing uses one thread.
- **Boards:** the V80 shell disables shell reconfiguration (`EN_SHELL_PBLOCK=0`),
  because Versal does not support nested reconfiguration.
- **Floorplans:** the U280 default comes from QShell; the V80 default is the
  one from Coyote's `10_app_reconfiguration` example.

The flake's versions default to the pinned Coyote and build the tools for the
given site. The `./lib` versions also need `tools` and `coyoteRoot`.

## Coyote examples

The flake builds Coyote's examples (`examples/` in the pinned Coyote) for the
boards of its `site` input, which defaults to
[doctor-cluster-xilinx](https://github.com/TUM-DSE/doctor-cluster-xilinx):

```sh
nix build .#examples.u280.hello_world        # host program, app and shell
nix build .#examples.u280.hello_world.app    # application only
nix build .#examples.u280.hello_world.shell  # the shell it needs
nix build .#examples.u280.hello_world.sw     # host program only
nix build .#examples.u280.shells.strm2       # a shell by name
```

The names drop Coyote's numbering: `hello_world`, `hls_vadd`,
`multitenancy`, `user_interrupts`, `reconfigure_shell`, `gpu_p2p`,
`perf_fpga`, `multithreading`, `perf_rdma`, `app_reconfiguration`,
`packet_sniffer` and `spinal_hdl`. The host program is `bin/<name>`.
Hardware builds need the Xilinx installation in the sandbox
(`extra-sandbox-paths`), like every other hardware build.

Each example declares the services it needs in `lib/coyoteExamples.nix`;
evaluation fails when they no longer match the example's `CMakeLists.txt`.
Examples with equal services share a shell, which `shells.<name>` lists under
a name derived from the services, such as `strm2` or `strm1-mem1-opt`.

Boards follow Coyote's support table:

- `perf_rdma` and `packet_sniffer` are U280 only, since Coyote has no
  networking on the V80.
- `app_reconfiguration` is V80 only. It hardcodes the U55C, and Coyote ships
  floorplans only for the U55C and the V80, so coyote-nix switches it to the
  V80 settings.
- `multitenancy` (four vFPGAs) and `app_reconfiguration` (two
  configurations) need shells that `mkCoyoteShell` cannot build yet. They are
  built in one piece through the board flow and have `.hw` instead of `.app`
  and `.shell`.
- `reconfigure_shell` and `gpu_p2p` have no hardware of their own.
  `gpu_p2p` builds against nixpkgs' ROCm for `gfx90a`.

`spinal_hdl` compiles its SpinalHDL kernel with sbt, which downloads its
dependencies. coyote-nix generates the kernel's Verilog beforehand in a
fixed-output derivation, so a changed kernel needs a new hash in
`lib/coyoteExamples.nix`.

### Another site

A site is a flake whose `lib.mkXilinxContext { pkgs, system }` returns:

```nix
{
  xilinxShareRoot = "/opt/xilinx";      # required
  xilinxShell = <derivation>;            # optional FHS shell for the tools
  boards.u280.xilinxVersion = "2023.2";  # one entry per board
  boards.v80.xilinxVersion = "2025.1";
}
```

Boards without a coyote-nix profile are ignored. Point coyote-nix at it with:

```nix
inputs.coyote-nix.inputs.site.follows = "my-site";
```

`follows` replaces the default, so doctor-cluster-xilinx, which needs SSH
access to doctor-cluster-config, is not fetched.

From Nix, `coyote-nix.lib.mkCoyoteExamples { pkgs; site; }` takes the
`mkXilinxContext` result directly, and optionally `coyoteRoot` for another
Coyote checkout and `examples` to build a subset.

## FPGA ownership tool

The flake pins `github:taugoust/fpgahog` and includes its runtime package in the
repository's default development shell and shells created by the flake's
`lib.mkCoyoteDevShell`. This only makes `fpgahog` available; entering a shell
never claims hardware or changes device permissions.

`claim` (in the Xilinx dev shells, and `nix run .#claim`) claims an FPGA
exclusively with no expiry, for example for several deployments in a row:

```sh
token="$(claim --board v80)"      # or --bdf <bdf>; --expiry 4h for a timed claim
deploy-hw --board v80 shell.pdi
deploy-hw --board v80 baseline.pdi
claim --release --token "$token"
```

The token is printed on stdout as one line and the release command on stderr.
If you already hold the FPGA, `claim` claims nothing new and prints no token.
`claim release --token <uuid>` (or `claim --release --token <uuid>`) releases
only the claim created with that token. `claim status --board <name>` prints
`alias=`, `bdf=`, then a `holder=` (a user, or `free`) and `token=` line per
claim; the token is empty for a claim made without one, such as a plain
`fpgahog claim`.

`deploy-hw` claims the FPGA before changing anything:

- If you already hold an exclusive claim on it (for example from `claim`),
  `deploy-hw` uses it and leaves it alone, also on failure and with `--release`.
- Otherwise it claims it (expiry `--claim-expiry <e>`, default never; `--hog[=<e>]`
  is the older spelling). It keeps the claim on success and prints a release
  command, and releases it on failure, including handled INT/TERM/HUP signals.
  `--release` also releases it on success.
- `--no-claim` skips claiming.

`deploy-hw --no-driver` stops after programming, rediscovery and hugepages,
before `insmod`; the endpoint must stay unbound after each rescan. The caller can
run its own checks and then load the driver with
`insert-driver --board <name> --driver <ko>`. A claim is kept as usual, but its
enforcement is verified only once the driver has created the device nodes:
run `sudo fpgahog reservation verify --bdf <bdf>` after loading it.

Ownership is the fpgahog token: `deploy-hw` and `claim --release` release only
the claim created with their token, never a reused one. Acquisition is atomic,
uses the FPGA inventory configured in `fpgahog` (matched by BDF, not a guessed
alias), and stops before any hardware operation if someone else holds the FPGA
or the host, naming the owner. A board without a driver may lack its device
nodes when it is claimed; after driver insertion `deploy-hw` reapplies and
verifies enforcement, and missing nodes or cables then fail the deployment.

Reservation operations use `sudo` unless already root. Authentication is
requested before acquisition; cleanup is non-interactive. If privileges expire
or cleanup otherwise fails, an explicit recovery command is printed. SIGKILL,
power loss, or a host crash cannot run shell cleanup; use the printed release
command (or the reservation token in `fpgahog status --verbose`) to recover.
Claims do not prevent root from bypassing them.

Consumers receive the tool after updating their `coyote-nix` input pin. The
builder accepts `fpgahogPackage` to override the package, or `null` to omit it.
Direct source imports of `lib/mkCoyoteDevShell.nix` remain dependency-free and
must supply that argument explicitly if the tool is wanted.

## Coyote compatibility pin

The flake pins the exact Coyote revision used by its checks and exposes it as `lib.defaultCoyote`. Consumers should normally follow this tested source instead of selecting Coyote and `coyote-nix` independently:

```nix
coyote-nix.url = "github:TUM-DSE/coyote-nix/<revision>";
coyote.follows = "coyote-nix/coyote";
```

A consumer may point `coyote` elsewhere when it intentionally needs another source revision. Such an override is outside the default tested pairing. The default pin proves the declared source and package checks only; it does not by itself claim complete FPGA synthesis or routing acceptance.

## Scope

Provided here:

- Xilinx tool wrappers (`vivado`, `hw_server`, `vitis_hls`), re-exported from fpga-nix
- common Coyote shell tools (`program-cli`, `deploy-hw`, `reconfigure-app`, driver lifecycle
  helpers), plus `hot-reset` and hugepages from fpga-nix
- generic Coyote hardware stage derivation builder
- verified, policy-scoped Coyote user-project source deltas with fail-closed protected-static gates
- generic U280/V80 Coyote board-flow builders
- reusable U280/V80 two-stage PR shell-export and app-only builders
- independently rootable link/opt/place/route/validate/image stages, so a failure keeps the work of earlier stages
- non-strict builds by default: bitstreams are built even when validation (routing, DRC, timing) fails, and record the result in `metadata/validation.json`; `strict = true` fails instead
- fast shell-only post-synthesis timing analysis with reusable checkpoints and a policy-only gate
- rootable linked Vivado QoR/post-place timing-oracle reports with an optional rejecting implementation gate
- generic Coyote kernel driver derivation and matrix builders
- reusable dev shell construction

Kept in consuming projects or site flakes:

- Xilinx installation path and available/preferred tool versions
- project source layout
- project package names
- project-specific CMake overrides
- project-specific simulation names and `xdb` defaults
- host/cluster inventory and driver-kernel policy

## Library functions

The flake exposes:

```nix
coyote-nix.lib.mkTools
coyote-nix.lib.mkCoyoteHwStagePackage
coyote-nix.lib.mkCoyoteSourceDelta
coyote-nix.lib.mkCoyoteBoardPackages
coyote-nix.lib.defaultCoyote
coyote-nix.lib.defaultCoyoteRevision
coyote-nix.lib.mkCoyoteShellPackage
coyote-nix.lib.mkCoyoteV80StaticCheckpointPackage
coyote-nix.lib.mkCoyoteAppPackage
coyote-nix.lib.mkCoyoteDriverPackage
coyote-nix.lib.mkCoyoteDriverPackages
coyote-nix.lib.mkCoyoteDriverChecks
coyote-nix.lib.mkCoyoteDevShell
coyote-nix.lib.mkCoyoteSourceChecks
coyote-nix.lib.mkCoyoteShell
coyote-nix.lib.mkCoyoteApp
coyote-nix.lib.mkCoyoteExamples
coyote-nix.lib.mkCoyoteExampleSoftware
coyote-nix.lib.mkApp
```

## Low-level hardware stage

`mkCoyoteHwStagePackage` runs one Coyote hardware stage: configure with CMake, execute caller-provided build commands, check expected artifacts, and install caller-selected outputs. Its environment declares the Python/Jinja renderer and JSON tooling used by Coyote generation and package metadata.

The stage runs on fpga-nix's stage runtime, which records the execution telemetry and checks
the expected artifacts. The Xilinx installation lives outside the Nix store, so the build
sandbox must be able to see `xilinxShareRoot`. Add it to `extra-sandbox-paths` in the host's
Nix configuration, or set `nixConfig.extra-sandbox-paths` in the consuming flake (Nix only
applies that for trusted users who accept the flake configuration). A stage fails before
configuring when the root is not visible.

`mkCoyoteSourceChecks { pkgs; coyoteRoot; }` returns reusable Nix checks for Coyote's generic resident-service control source contract: control-enabled/stream-only/disabled generation on U280 and V80, AXI-Lite splitter simulation, and host API compilation.

```nix
let
  tools = coyote-nix.lib.mkTools {
    inherit pkgs coyoteRoot xilinxShareRoot;
  };
in
coyote-nix.lib.mkCoyoteHwStagePackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./hw;
  pname = "my-u280-stage";
  platform = "u280";
  coyotePlatform = "ultrascale";
  xilinxVersion = site.boards.u280.xilinxVersion;
  buildCommands = [ "make project" "make bitgen" ];
  expectedPaths = [ "bitstreams/cyt_top.bit" ];
}
```

## Board-flow hardware packages

`mkCoyoteBoardPackages` builds conventional Coyote board flows for supported boards. It encodes Coyote mechanics such as checkpoint handoff, synth/routed/bitgen stages, final artifact installation, and simulation runtime export. It does not choose Xilinx versions; those must be supplied by the caller.

```nix
coyote-nix.lib.mkCoyoteBoardPackages {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./hw;
  pnamePrefix = "my-project";
  projectName = "my-project";

  boards = {
    u280 = {
      xilinxVersion = site.boards.u280.xilinxVersion;
      simXilinxVersion = site.boards.u280.simXilinxVersion;
    };

    v80 = {
      xilinxVersion = site.boards.v80.xilinxVersion;
      simXilinxVersion = site.boards.v80.simXilinxVersion;
    };
  };
}
```

This produces public packages named by default:

- `<pnamePrefix>-u280-elaboration`
- `<pnamePrefix>-u280-synth`
- `<pnamePrefix>-u280-routed`
- `<pnamePrefix>-u280-static`
- `<pnamePrefix>-u280`
- `<pnamePrefix>-u280-sim` when `simXilinxVersion` is supplied
- `<pnamePrefix>-v80-synth`
- `<pnamePrefix>-v80-routed`
- `<pnamePrefix>-v80`
- `<pnamePrefix>-v80-sim` when `simXilinxVersion` is supplied

The U280 elaboration package runs production project generation and top-level RTL elaboration for every user unit without synthesis or implementation. U280 synthesis depends on this fail-closed source-closure gate. Later stage packages remain independently rootable.

A U280 build may reuse the protected static portion of an earlier build's routed outer shell (its `coyoteTwoStage.physical.units.shell.validate` stage). A loose `staticCheckpointDirectory` is rejected. Supply the stage, checkpoint hash, originating Coyote source identity, and fixed-route count instead:

```nix
boards.u280.staticCheckpoint = {
  stage = validatedShellStage; # derivation, not a loose pathname
  checkpointSha256 = "<sha256 of checkpoints/shell_routed.dcp>";
  coyoteSourceId = builtins.hashString "sha256" (toString coyoteRoot);
  fixedRouteNets = 151901; # from reports/shell_route_status.rpt
};
```

The importer checks the checkpoint hash, complete error-free routing and the exact fixed-route count, and warns if the source failed validation. The resulting contract preserves the canonical `inst_shell` partition pins while treating placement and fixed routing outside that replacement cell as protected static state; application linking must reject drift rather than unlock it.

For a U280 flow that implements one seed application together with the shell but only needs a full deployment image, set `finalEnablePr = false` on the board. Synthesis and routing retain their configured PR hierarchy; only the final bitstream invocation uses the routed aggregate checkpoint directly instead of expecting separately finalized `config_*` and recombined-shell checkpoints. Omitting the option preserves the generated Coyote bitgen mode.

## Two-stage PR shell and application packages

`mkCoyoteShellPackage` builds an `EN_PR=1` shell and exports the locked shell contract. `mkCoyoteAppPackage` accepts that exact derivation, passes it to Coyote as `SHELL_PATH`, and builds only application partial artifacts with `BUILD_APP=1`.

Hardware constructors keep Vitis HLS required by default. Pure RTL configurations with networking disabled may set `requiresVitisHls = false`; corrected Coyote source still detects configured `hls/<kernel>` inputs and fails closed if HLS is actually required.

```nix
shell = coyote-nix.lib.mkCoyoteShellPackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./shell-hw;
  pname = "my-u280-shell";
  board = "u280"; # or "v80"
  xilinxVersion = site.boards.u280.xilinxVersion;
  cmakeFlags = [ "-DFPLAN_PATH=${./floorplan.xdc}" ];
};

app = coyote-nix.lib.mkCoyoteAppPackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./app-hw;
  pname = "my-u280-app";
  shellPackage = shell;
};
```

The shell package contains `export.cmake`, `checkpoints/shell_routed_locked.dcp`, reports/checkpoints, boot and board-applicable partial artifacts, and compatibility metadata. The app package contains only `config_*` application partials, app-build reports/checkpoints, and metadata tied to the exact shell.

See [`docs/two-stage-packages.md`](docs/two-stage-packages.md) for the complete API, output layouts, board differences, compatibility contract, and consumer guidance.
For qualified U280 parent reuse, see the optional
[`subdivisionReference`](docs/subdivision-reference.md) input. V80 applications can
opt into project elaboration with `enableElaboration = true`; parent block-design
OOC synthesis may run, but application placement/routing does not.

The established `mkCoyoteBoardPackages` arguments and existing package names are unchanged; the U280 elaboration, synthesis, and routed outputs are additive. Standalone non-two-stage consumers do not need to migrate.

## Verified U280 user-project source deltas

A consumer that must retain an accepted U280 static checkpoint's exact Coyote source identity while applying a later user-project-generation fix can construct a verified source delta:

```nix
userProjectCoyoteSource = coyote-nix.lib.mkCoyoteSourceDelta {
  inherit pkgs;
  baseSource = coyoteBase;
  candidateSource = coyoteCandidate;
  patch = ./coyote-user-project.patch;
  baseSourceId = builtins.hashString "sha256" (toString coyoteBase);
  candidateSourceId = builtins.hashString "sha256" (toString coyoteCandidate);
  patchSha256 = builtins.hashFile "sha256" ./coyote-user-project.patch;
  changedPaths = [ "scripts/cr_prjcts/cr_user.tcl.in" ];
  policy = "user-project-generation";
};
```

Both sources and the patch must be immutable Nix paths, source revisions and identities must match, and the declared sorted path set must equal both the complete candidate-tree delta and the patch. The policy permits only user-project-generation sources and their generic contract tests; it rejects deletions, mode changes, symlinks, undeclared files, and non-identical patch postimages. The output reconstructs the candidate from the base plus patch and records canonical manifests and completion metadata. Every consuming hardware stage re-verifies that proof before CMake configuration.

Pass the result as `userProjectCoyoteSource` to `mkCoyoteAppPackage`, or to `mkCoyoteBoardPackages` only for an imported-static U280 flow. V80, mixed-board, non-imported-static, unverified, base-mismatched, and arbitrary alternate-source uses fail during evaluation. Static import and static construction continue to use `coyoteRoot`; only U280 user-project elaboration and downstream application stages use the verified effective source.

A source-delta build additionally compares the accepted reference checkpoint with candidate link, place, and route checkpoints. Each gate requires identical physical partition pins and byte-identical manifests of placement-fixed cells and route-fixed nets outside the reconfigurable partition. Missing or empty evidence, a changed checkpoint/source identity, any protected-static drift, or a rejected gate prevents downstream image generation. This mechanism is a narrow repair path, not general permission to build a shell and application from unrelated Coyote revisions.

## Driver package matrix

The flake-exported `mkCoyoteDriverPackage` and `mkCoyoteDriverPackages` use a
separately locked `coyoteDriver` input following Coyote's `develop` branch. This includes
platform namespaces, DMA page-pinning/writeback safety and Linux 7.1+ dma-buf compatibility
without changing the FPGA `coyote` input. The caller still supplies the host kernel;
this does not select or upgrade it. `defaultDriverSource` and
`defaultDriverRevision` expose the selected source for provenance.

Pass `driverSource = coyoteRoot;` to explicitly build a shell-matched historical
driver, or provide another compatible source. Direct `import ./lib` users retain
the historical `driverSource ? coyoteRoot` default; the separate pin is supplied
by the flake API, not by filesystem imports. Driver/kernel and hardware runtime
compatibility still require validation.

`mkCoyoteDriverPackages` builds the conventional Coyote driver package matrix for a set of site-provided host kernels and target platforms:

```nix
coyote-nix.lib.mkCoyoteDriverPackages {
  inherit pkgs coyoteRoot;
  driverKernels = site.driverKernels;
  targetPlatforms = site.targetPlatforms;
}
```

By default this produces packages named:

```text
coyote-driver-<targetPlatform>-<hostName>
```

The site flake still owns host inventory and kernel policy; this helper only encodes the generic package-matrix mechanics.

Both builders accept `driverVariant`. Through the flake API (`coyote-nix.lib`) it
defaults to the target platform, i.e. the isolated driver of each platform:
`coyote_driver_versal` for V80 and `coyote_driver_ultrascale_plus` for U280. Pass
`driverVariant = "legacy";` for the single legacy `coyote_driver`. A nonlegacy
variant must match `targetPlatform`; the matrix also accepts a function of
`{ hostName, targetPlatform }`. Direct `import ./lib` users keep the historical
`"legacy"` default (their default source is `coyoteRoot`). The default driver
source supports both identities; a historical `driverSource` override must
provide variant support or select `"legacy"`.

Legacy produces `coyote_driver.ko`; isolated variants produce
`coyote_driver_<family>.ko`, installed at the package root and under the kernel's
`extra/` directory. `share/coyote/driver-identity.json` records `driverVariant`,
`moduleName` and `targetPlatform`; the same values are exposed as package
attributes. Identity is derived from the variant, not an arbitrary filename.
Default package discovery requires exactly one root `.ko` and refuses ambiguity.

The isolated drivers name their nodes `/dev/coyote_<family>_fpga_<board>_*`
instead of `/dev/coyote_fpga_<board>_*`. A Coyote host library that selects the
namespace from the existing nodes (Coyote `develop` from the "select the device
namespace" change) works with either driver without configuration; older
namespace-capable libraries need `COYOTE_DEVICE_PREFIX=coyote_ultrascale_plus_fpga`
or `coyote_versal_fpga`, and libraries without namespaces only work with the legacy
driver. Device indices are local to each module. `mkTools` must likewise
receive a namespace-capable `coyoteRoot` for `reconfigure-app`. There are no
conflicting legacy device aliases or automatic IPC permission changes.

### Driver qualification

`mkCoyoteDriverChecks` takes `pkgs`, `coyoteRoot`, `driverKernel`, optional
`driverSource`, and optional `hostName` (default `"unknown"`). Like the driver
builders, the flake API defaults `driverSource` to `coyoteDriver`; direct library
imports default it to `coyoteRoot`. Both tests and modules use `driverSource`,
including its userspace sources, independently of the FPGA source.

```nix
let
  qualification = coyote-nix.lib.mkCoyoteDriverChecks {
    inherit pkgs coyoteRoot;
    driverSource = namespaceCapableCoyote;
    driverKernel = site.driverKernels.buildHost;
    hostName = "buildHost";
  };
in {
  checks.${system} = {
    driver-namespace = qualification.namespace;
    driver-modules = qualification.modules;
  };
  packages.${system}.driver = qualification.drivers.ultrascale_plus-ultrascale_plus;
}
```

`namespace` runs Coyote's `tests/device_namespace_test.py` (real userspace
constructor/path/mutex behavior under ASan/UBSan). `modules` builds legacy and
isolated modules for both UltraScale+ and Versal against the supplied kernel,
then runs `tests/driver_variant_test.py` for identities, aliases, symbols and
vermagic. `drivers` exposes those same four packages as
`<targetPlatform>-<driverVariant>` for reuse. Instantiate once per kernel for a
site matrix; namespace checks can be shared. These are device-free checks, not
hardware or DMA acceptance.

Run `nix build .#coyote-driver-qualification` to qualify the default driver source.
This is an explicit opt-in package, not a default flake check. It fails rather than
silently skipping missing producer tests/features. For an unpublished local producer branch,
from the coyote-nix checkout use a temporary override (substitute your checkout
and branch; do not commit local dependencies):

```sh
nix build .#coyote-driver-qualification --no-write-lock-file \
  --override-input coyoteDriver "git+file://$PWD/../Coyote?ref=my-driver-branch"
```

This package uses the flake's baseline kernel. Use the library API for the exact
site kernel; the override does not modify the independently pinned FPGA input.

## Dev shell board context

`mkCoyoteDevShell` accepts an optional `board` attrset, such as one supplied by a site flake. When present, it fills the Coyote board defaults used by the shell:

```nix
coyote-nix.lib.mkCoyoteDevShell {
  inherit pkgs tools coyoteRoot;
  withXilinx = true;
  board = site.boards.u280;
}
```

Explicit arguments still override board-derived defaults. The expected board fields are:

```nix
{
  board = "u280";
  coyotePlatform = "ultrascale";
  targetPlatform = "ultrascale_plus";
  partHint = "xcu280";
  xilinxVersion = "...";
}
```

## Optional XSDB tool

`mkTools` accepts `toolDataOverlay = { version = "2025.1"; root = <store path>; }`
and passes it to fpga-nix's declared tool-data overlay; `tools.toolDataOverlayManifest`
records it. `lib/xilplmiSparseIpiToolData.nix` packages the xilplmi_v2_2 sparse-IPI
interrupt-dispatch repair for Vivado 2025.1 as such a root. Its unmodified vendor
sources (`lib/xilplmiVendorSources.nix`) are taken from the site's Vivado 2025.1
installation under `xilinxShareRoot` and checked against pinned content hashes, so the
sandbox must see the installation (`extra-sandbox-paths`). The device-free check
`xilplmi-sparse-ipi-regression` runs the original and packaged handlers.

`mkTools` exposes `tools.xsdb` for consumers that need the standard Xilinx debugger.
Add it explicitly to a development shell; it is not added to the default tools or
embedded bundle. `COYOTE_NIX_XILINX_VERSION` selects the Vitis installation, using
the same `xilinx-shell` wrapper as the existing embedded tools. A missing XSDB
executable fails rather than falling back to another version. This supplies the
executable only, not an R5 boot or board-recovery procedure.

## Deployment helpers

Deployment helpers do not bake in or infer project package names. `program-cli` and `deploy-hw` require an explicit image path, either as a positional argument or via `FPGA_BITSTREAM`:

```sh
program-cli path/to/image.bit
FPGA_BITSTREAM=path/to/image.bit deploy-hw
```

A consuming project that has an unambiguous default image should provide its own wrapper that passes that image path to these generic tools.

`program-cli`, and `hw_server` inside Coyote dev shells, use platform-specific default
ports so UltraScale+ and Versal sessions can coexist: `3121` for U280/UltraScale+ and `3122`
for V80/Versal. Override with `FPGA_NIX_HW_SERVER_PORT` (or the older
`COYOTE_NIX_HW_SERVER_PORT`, or `HW_SERVER_PORT`) for multiple cards of the same platform.
Outside a Coyote dev shell, fpga-nix's `hw_server` defaults to `3121`.

`hw_server` logs default to `$HW_SERVER_LOG`, then `$XDG_RUNTIME_DIR/hw_server-<port>.log`, then `/tmp/hw_server-$UID-<port>.log`. The wrappers pre-create logs with world-writable permissions where possible, and fall back to the per-user `/tmp` path if the requested log is not writable.

For hosts with multiple identical FPGA parts, site inventory should provide `FPGA_JTAG_TARGET` as a Vivado hardware-target substring (for example a cable serial). `program-cli` filters `get_hw_targets` by that value before selecting the single device matching `FPGA_PART_HINT`.

`program-cli` refuses preexisting `hw_server` processes on its selected port,
even when owned by the same Unix user. Select an unused port or ask the server's
owner to stop it; the helper only cleans up the server session it launches.

`deploy-hw` runs the manual sequence:

```sh
unload-driver
hot-reset
program-cli image.bit|image.pdi
hot-reset
set-hugepages
insert-driver [driver.ko] image.bit|image.pdi
```

The driver module defaults to the site's driver package for this host
(`nix build <project>#coyote-driver-<platform>-<host>`, built for the kernel in the
pinned doctor-cluster-config). `deploy-hw --driver <ko>` or `COYOTE_DRIVER_KO=<ko>`
uses an explicit module instead and skips the package lookup; `insert-driver`
takes it as its first argument or from `COYOTE_DRIVER_KO`. The module's kernel
release must match the running kernel either way. On a mismatch, the tools stop
before changing anything and print the module and where it came from, the running
kernel, the current system's kernel and NixOS configuration revision where the host
reports them, and the fixes: reboot into the current system's kernel, update
doctor-cluster-config, or pass a driver built for the running kernel.

`--dry-run` (on `deploy-hw`, `insert-driver`, `unload-driver`, `program-cli` and
`hot-reset`) runs the tool's read-only checks (arguments, image kind, driver
vermagic and aliases, endpoint, root port and bindings) and prints every command
that would change the host or the board (claim, `rmmod`, the root port's
`power/control`, hot reset and rescan, programming, hugepages, `insmod`) without running it. It fails where a real run
would fail. fpga-nix's `hot-reset` has no dry run, so its own reset-domain checks
run only in a real run; the dry run prints the command and checks that the
endpoint is unbound. `program-cli --dry-run` does not enter the Xilinx dev shell.

From the first `hot-reset` until `insert-driver` has returned (with `--no-driver`,
until the hugepages are set), `deploy-hw` holds the FPGA's root port runtime-active
(`power/control=on`; the board's root port, or the endpoint's parent without
`--board`) and then restores the previous value, also on failure or a signal. A suspended port reads `ffff` for the endpoint, which can then
vanish or come back without its BARs.

It is only for full-device programming. Do not pass a U280 application `.bin` to `deploy-hw`; unsupported image types are rejected during preflight before the driver is unloaded or any hardware action begins.

### Board facts

The hardware tools (`deploy-hw`, `insert-driver`, `unload-driver`, `program-cli`,
`hot-reset`) take a board name and look up that FPGA's facts for the current host
in the site's board facts (doctor-cluster-xilinx's `hosts`, which `mkTools` takes
as `boardFacts`; the flake passes its `site` input's):

```sh
deploy-hw --board v80 image.pdi
```

The host is `COYOTE_HOST_NAME` or the short host name. Every fact can be set
separately, and an explicit flag or variable wins over the looked-up value:

| Fact | Flag | Variables |
| --- | --- | --- |
| board | `--board` | `COYOTE_NIX_BOARD` (sets `FDEV_NAME`) |
| endpoint | `--bdf` | `FPGA_BDF` |
| driver platform | `--target-platform` | `TARGET_PLATFORM`, `COYOTE_NIX_TARGET_PLATFORM` |
| part | `--part-hint` | `FPGA_PART_HINT` |
| root port | `--root-port` | `FPGA_ROOT_PORT` |
| rescan method | `--rescan` | `FPGA_NIX_HOT_RESET_RESCAN_METHOD` |
| JTAG target | `--jtag-target` | `FPGA_JTAG_TARGET` |
| hw_server port | `--hw-server-port` | `FPGA_NIX_HW_SERVER_PORT`, `COYOTE_NIX_HW_SERVER_PORT`, `HW_SERVER_PORT` |
| UARTs | `--uarts` | `COYOTE_NIX_UARTS` |
| other FPGAs | `--other-fpgas` | `COYOTE_NIX_OTHER_FPGAS` (`bdf[=expected-driver] ...`) |

Each tool prints the values it uses and where each came from, including the
looked-up value when an explicit one differs. A known root port must be the
endpoint's parent PCIe port; otherwise the tools stop before changing anything,
because the BDF or the root port is wrong. Without `--board`, the tools use the
flags and variables only, as before.

`insert-driver`, `unload-driver`, and `deploy-hw` require an endpoint BDF (from
`--board`, `--bdf` or `FPGA_BDF`) identifying an
existing endpoint (for example `0000:01:00.0`). Module insertion checks the internal
module name, vermagic kernel release and actual PCI aliases against the selected
endpoint's modalias, not the filename alone. Supported names are `coyote_driver`,
`coyote_driver_ultrascale_plus` and `coyote_driver_versal`. `deploy-hw` runs the
same check before unloading or programming; insertion rechecks after programming.
This catches wrong-platform legacy binaries despite their identical names. It is
not proof of kernel configuration, signatures, or shell ABI compatibility.
Before programming, `deploy-hw` requires matching aliases only while a Coyote
driver serves the endpoint. An endpoint without a driver, such as a card still
running its factory image, is programmed, and insertion checks the aliases
against the programmed endpoint.

Insertion refuses an already-loaded driver; unload it explicitly before requesting
a different binary. Full deployment may switch from legacy to an isolated module,
but refuses an already-loaded requested module outside the selected binding
before disrupting the current owner. Removal uses only the selected endpoint's
actual supported owner; an unbound endpoint is a no-op. It refuses foreign
ownership and a driver bound to other endpoints. It calls `rmmod` while still
bound so kernel reference checks protect open clients; successful unregister
unbinds the endpoint, and removal failures propagate without an earlier sysfs
unbind. These checks do not make
`insmod` endpoint-scoped: it can probe every matching unbound device. `hot-reset` requires an exclusive, directly attached FPGA slot with all functions
unbound. It rejects other bridge descendants and bound siblings before mutation,
rescans only the verified subordinate bus, and attempts to restore and verify
bridge control after a failed or interrupted reset. If initial rediscovery misses
the endpoint, it rechecks the domain and repeats that same scoped scan within
`COYOTE_NIX_HOT_RESET_READY_TIMEOUT_S`, using the existing readiness poll interval.
It never repeats the reset or falls back to a global scan. It refuses to overwrite
unexpected concurrent control changes. This is not automatic recovery for absent
endpoints, shared bridges, or a failed host; verify exclusive ownership before use.

After a rescan, Linux binds any loaded driver whose IDs match the rediscovered
functions, so on a shared host someone else's driver could take the board. Before
changing anything, `deploy-hw` and `hot-reset` record the bindings of the host's
other FPGAs (the board facts' other FPGAs, plus every other Xilinx or Intel PCI
function) and note any that differ from the facts' expected driver. After every
rescan, the endpoint must be unbound or bound to the Coyote driver being loaded
(any Coyote driver for `hot-reset` alone), and the other FPGAs' bindings must be
unchanged; `deploy-hw` checks the other FPGAs again after `insmod`. Otherwise the
tool stops with an error and leaves every binding as it is.

With a compatible shell already programmed and its Coyote driver active, load one application partial into a vFPGA with:

```sh
reconfigure-app --device 0 --vfpga 0 path/to/vfpga.bin
```

Versal application `.pdi` files are accepted as well. `reconfigure-app` calls Coyote's existing `cRcnfg::reconfigureApp` path; it does not unload the driver, program through JTAG, reset PCIe, or select a shell. Use `--dry-run` to validate the image path and IDs without opening a Coyote device.
