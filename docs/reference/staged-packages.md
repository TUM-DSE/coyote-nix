# Staged packages

`mkCoyoteShellPackage` builds an `EN_PR=1` Coyote shell and exports its locked checkpoint. `mkCoyoteAppPackage` builds an app against that exact shell with `BUILD_APP=1`. Each Vivado phase is its own derivation ([design](../design/staged-implementation.md)). `mkCoyoteShell` and `mkCoyoteApp` call these.

## mkCoyoteShellPackage

```nix
coyote-nix.lib.mkCoyoteShellPackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./shell-hw;
  pname = "my-u280-shell";
  board = "u280";
  xilinxVersion = "2023.2";
  cmakeFlags = [ "-DFPLAN_PATH=${./floorplan.xdc}" ];
}
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `tools`, `coyoteRoot`, `xilinxShareRoot` | required | nixpkgs, [`mkTools`](tools.md#mktools) result, Coyote source, Xilinx root |
| `hwSource` | required | Coyote project with a seed app for configuration 0 and an app floorplan |
| `pname` | required | package name |
| `board` | required | `"u280"` or `"v80"` |
| `xilinxVersion` | required | exact Vivado version |
| `xilinxShell` | `null` | FHS shell the Xilinx wrappers run in |
| `imageTools` | `tools` | tools for the final bitgen stage only |
| `requiresVitisHls` | `true` | `false` for pure-RTL shells without networking |
| `staticPath` | `<coyote>/hw/checkpoints` | static checkpoint directory |
| `cmakeFlags` | `[ ]` | shell and service settings |
| `provenance` | `{ }` | JSON data recorded in `metadata/shell.json` |
| `implementation` | `{ }` | [implementation recipe](#implementation-recipe) |
| `strict` | `false` | fail when validation fails |
| `synthesisAnalysis` | `{ }` | [synthesis analysis](#synthesis-analysis-and-timing-oracle) policy |
| `timingOracle` | `{ }` | [timing oracle](#synthesis-analysis-and-timing-oracle) policy |
| `greyboxApplications` | `false` | replace the seed app by a grey box after linking, so every interface gets a partition pin |
| `subdivisionReference` | `null` | U280 only: a qualified [`pr_subdivide` start checkpoint](#subdivision-reference) |
| `version` | `"0.1.0"` | |

coyote-nix appends and owns `FDEV_NAME`, `BUILD_APP=0`, `BUILD_STATIC=0`, `BUILD_SHELL=1`, `EN_PR=1`, `EN_SHELL_PBLOCK` (1 on the U280, 0 on the V80) and `STATIC_PATH`. A V80 shell with several regions and no `staticPath` synthesizes a matching static checkpoint first.

### Shell output

```text
export.cmake
checkpoints/shell_routed_locked.dcp
bitstreams/cyt_top.bit|pdi            full image
bitstreams/shell_top.bin              U280 only
bitstreams/config_0/vfpga_c0_<r>.*    seed app partials
reports/                              timing, utilization, route status
metadata/shell.json                   board, flow settings, interfaces, provenance, hashes
metadata/compatibility-id
metadata/validation.json              accepted or rejected, with reasons
metadata/artifacts.json
```

## mkCoyoteAppPackage

```nix
coyote-nix.lib.mkCoyoteAppPackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./app-hw;
  pname = "my-u280-app";
  shellPackage = shell;
}
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `tools`, `coyoteRoot`, `xilinxShareRoot` | required | as for the shell; `coyoteRoot` must be the shell's |
| `hwSource`, `pname` | required | app project, package name |
| `shellPackage` | required | the derivation from `mkCoyoteShellPackage` |
| `board` | from the shell | optional assertion |
| `xilinxShell`, `requiresVitisHls`, `cmakeFlags`, `provenance`, `implementation`, `strict`, `version` | | as for the shell |
| `nativeBuildInputs` | `[ ]` | tools for the app's own generators |
| `enableElaboration` | `false` | V80: add an elaboration preflight stage (U280 always has one) |
| `rebuildRegions` | `null` | V80: implement only these regions ([design](../design/region-rebuilds.md)) |
| `writeFullImage` | `false` | V80: also write `bitstreams/config_0/full_image/cyt_top.pdi` |
| `userProjectCoyoteSource` | `null` | U280: a [verified source delta](board-packages.md#mkcoyotesourcedelta) |

The board and Xilinx version come from the shell. coyote-nix appends `FDEV_NAME`, `BUILD_APP=1`, `BUILD_STATIC=0`, `BUILD_SHELL=0`, `EN_PR=1`, `EN_SHELL_PBLOCK` and `SHELL_PATH=<shellPackage>`. `-DREQUIRE_PR_VERIFY:BOOL=ON` in `cmakeFlags` rejects shell compatibility findings instead of warning ([design](../design/shell-compatibility.md)). `APP_REBUILD_REGIONS` and `APP_WRITE_FULL_IMAGE` flags are refused; use the arguments.

### App output

```text
bitstreams/config_0/vfpga_c0_<r>.bin|pdi
bitstreams/config_0/full_image/       with writeFullImage
checkpoints/                          the routed app checkpoint
reports/config_0/app_link_partition_pins_c0.json
reports/config_0/app_link_integrity_c0.json
metadata/app.json                     shell path and ID, sources, provenance, hashes
metadata/application-id
metadata/shell.json                   copy of the shell's
metadata/shell-compatibility-id
metadata/validation.json
```

The app package never contains the shell's full image, shell partial or checkpoint.

## Implementation recipe

Both constructors take `implementation`:

| Field | Default | Meaning |
| --- | --- | --- |
| `resources.cores` | 8 | Vivado threads; V80 routing always uses 1 |
| `directives.{opt,place,physOpt,route,postRoutePhysOpt,finalRoute}` | `"project"` | Vivado directives; `"project"` keeps Coyote's `BUILD_OPT` defaults |
| `enforceTiming` | `false` | reject a timing failure in `validate` |
| `topology` | `{ configurations = 1; regions = 1; }` | one configuration; 1 to 15 regions on the V80 |
| `incrementalReference` | `null` | U280: an earlier build's `coyoteTwoStage.stages.validate`, for an incremental branch |
| `placementPortfolio` | `null` | V80 apps: [placement candidates](#placement-portfolio) |

Changing a directive rebuilds only the stages from that phase on.

## Stages

Every shell and app has `coyoteTwoStage`: metadata (`board`, `xilinxVersion`, `expectedBitstreams`, `topology`, ...) and `stages`, one derivation per stage:

| Stage | Shell | App | Contents |
| --- | --- | --- | --- |
| `residentShellSynthesis` | yes | | the shell without seed app or static checkpoint |
| `elaboration` | | yes | project generation and RTL elaboration |
| `synth` | yes | yes | seed or app synthesis |
| `link`, `opt`, `place`, `route`, `validate` | yes | yes | one Vivado phase each |
| `validationGate`, `routed` | yes | yes | the validation result ([validation](../design/validation.md)) |
| `dynamic`, `finalize` | yes | | the configuration 0 implementation inside the shell |
| `timingOracle`, `timingGate` | yes | | linked timing prediction |
| `synthesisAnalysis`, `synthesisGate` | with `synthesisAnalysis.enable` | | post-synthesis timing estimate |
| `incremental.{opt,place,route,validate,gate}` | with `incrementalReference` | | incremental branch; images use the clean path |
| `placementCandidates.<id>`, `placementRecommendation` | | with `placementPortfolio` | |

Each phase stage installs its checkpoint, Coyote's reports and `metadata/execution.json`. Build one with `nix build .#<shell>.coyoteTwoStage.stages.route`.

## Synthesis analysis and timing oracle

| Field | Default | Meaning |
| --- | --- | --- |
| `synthesisAnalysis.enable` | `false` | add `synthesisAnalysisRaw`, `synthesisAnalysis` and `synthesisGate` |
| `synthesisAnalysis.rejectSetupWnsBelow`, `.passSetupWnsAtLeast` | 0.0, 0.5 | estimated setup WNS (ns): `FAIL` below, `PASS` at or above, else `MARGINAL` |
| `synthesisAnalysis.maximumLogicLevels` | `null` | optional logic-level limit |
| `timingOracle.rejectRqaBelow`, `.passRqaAtLeast` | 3, 4 | Vivado QoR score (1 to 5), the same way |
| `maxPaths` (both), `synthesisAnalysis.maxFanoutNets` | 100 | report sizes |

The gates fail on `FAIL`. The images never depend on them. `enforce` is accepted but has no effect. See [validation and timing](../design/validation.md#early-timing-checks).

## Placement portfolio

A V80 app can branch two or three placement candidates from its optimized checkpoint:

```nix
implementation.placementPortfolio = {
  candidates = [
    { id = "balanced"; placeDirective = "SSI_BalanceSLRs"; physOptDirective = "AggressiveExplore";
      resources = { cores = 4; ramMiB = 65536; scratchMiB = 131072; licenses = [ "vivado-implementation" ]; }; }
    # one or two more
  ];
  routeCandidates = [ ];   # at most two ids, chosen after reading the diagnosis
  recommendationPolicy = { schemaVersion = 1; api = "coyote-nix.placement-recommendation-policy/v1";
    maxRouteCandidates = 2;
    weights = { rqa = 1000000; setupSlackPerPs = 1; logicLevelPenalty = 100; congestionPenalty = 1000; }; };
};
```

`placementCandidates.<id>` holds each place stage and its `diagnosis`. `placementRecommendation` ranks them as advice only. Copy the chosen ids into `routeCandidates` to route them. The image does not change.

## Subdivision reference

```nix
subdivisionReference = {
  checkpoint = "${parent}/checkpoints/shell_routed.dcp";
  checkpointSha256 = "<sha256>";
  staticCheckpoint = "${referenceStatic}/static_routed_locked_u280.dcp";
  staticCheckpointSha256 = "<sha256>";
};
```

A U280 shell then starts nested DFX (`pr_subdivide`) from an earlier implemented parent, without a fresh outer link, place and route. Both files must be store paths. The build checks both hashes, and that `staticPath` holds the same static checkpoint. The hashes prove the bytes, not that the DFX boundary fits: qualify the parent first.
