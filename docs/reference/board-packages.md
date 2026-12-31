# Board flow and sources

## mkCoyoteBoardPackages

Builds a Coyote project in one piece, shell and app together, through Coyote's board flow. Use it for what the staged packages do not cover, such as several configurations.

```nix
coyote-nix.lib.mkCoyoteBoardPackages {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./hw;
  pnamePrefix = "my-project";
  boards = {
    u280 = { xilinxVersion = "2023.2"; simXilinxVersion = "2022.2"; };
    v80.xilinxVersion = "2025.1";
  };
}
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `pkgs`, `tools`, `coyoteRoot`, `xilinxShareRoot`, `hwSource` | required | as for the staged packages |
| `pnamePrefix` | required | package name prefix |
| `boards` | required | per-board options, below |
| `projectName` | `pnamePrefix` | project name in the simulation package |
| `xilinxShell`, `requiresVitisHls`, `nativeBuildInputs`, `version` | | as for the staged packages |
| `strict` | `false` | fail a build whose Vivado log reports unmet timing |
| `userProjectCoyoteSource` | `null` | a [verified source delta](#mkcoyotesourcedelta); only for a U280-only flow with `staticCheckpoint` |

| Board option | Meaning |
| --- | --- |
| `xilinxVersion` | required Vivado version |
| `simXilinxVersion` | also build `<prefix>-<board>-sim`, a simulation project |
| `enable` | `false` skips the board |
| `cmakeFlags`, `appCmakeFlags`, `routedCmakeFlags`, `staticCmakeFlags`, `simCmakeFlags` | flags for all or some stages |
| `staticCheckpoint` | U280: reuse the static part of an earlier routed shell (below) |
| `finalEnablePr` | U280: `false` writes only the full image from the routed checkpoint |
| `staticBuild` | V80: also keep the static checkpoint |
| `configurations` | V80: number of app configurations; above 1 writes one partial per configuration |
| `<stage>Pname` | rename a package, such as `synthPname` or `finalPname` |

Packages, per board:

| Package | U280 | V80 |
| --- | --- | --- |
| `<prefix>-<board>-elaboration` | yes | |
| `<prefix>-<board>-synth` | yes | yes |
| `<prefix>-<board>-routed` | yes | yes |
| `<prefix>-<board>-static` | yes | |
| `<prefix>-<board>` | yes | yes |
| `<prefix>-<board>-sim` | with `simXilinxVersion` | with `simXilinxVersion` |

`staticCheckpoint` takes the stage, not a loose directory:

```nix
boards.u280.staticCheckpoint = {
  stage = shell.coyoteTwoStage.physical.units.shell.validate;
  checkpointSha256 = "<sha256 of checkpoints/shell_routed.dcp>";
  coyoteSourceId = builtins.hashString "sha256" (toString coyoteRoot);
  fixedRouteNets = 151901;   # from reports/shell_route_status.rpt
};
```

The import checks the hash, complete routing and the fixed-route count. Linking then refuses any drift of the static placement or routing.

## mkCoyoteHwStagePackage

One Coyote hardware stage: configure with CMake, run commands, check outputs, install them.

```nix
coyote-nix.lib.mkCoyoteHwStagePackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./hw;
  pname = "my-u280-stage";
  platform = "u280";
  coyotePlatform = "ultrascale";
  xilinxVersion = "2023.2";
  buildCommands = [ "make project" "make bitgen" ];
  expectedPaths = [ "bitstreams/cyt_top.bit" ];
}
```

| Argument | Default | Meaning |
| --- | --- | --- |
| `platform`, `coyotePlatform`, `xilinxVersion` | required | board, Coyote platform (`ultrascale`, `versal`), Vivado version |
| `cmakeFlags` | `[ ]` | CMake flags |
| `buildCommands` | `[ ]` | commands run in the build directory |
| `expectedPaths` | `[ ]` | files that must exist afterwards |
| `preConfigureSetup`, `preBuildSetup`, `extraInstallPhase` | `""` | shell snippets |
| `cores` | 8 | Vivado threads |
| `checkTimingLog` | `false` | fail when the Vivado log reports unmet timing |

It also takes `requiresVitisHls`, `nativeBuildInputs`, `xilinxShell`, `extraAttrs`, `description` and `version`. It writes `metadata/execution.json`.

## mkCoyoteV80StaticCheckpointPackage

Gives a custom V80 static build the checkpoint names Coyote's V80 flow expects:

```nix
coyote-nix.lib.mkCoyoteV80StaticCheckpointPackage {
  inherit pkgs;
  staticPackage = customV80Static;
  pcieGeneration = 5;   # 4 or 5
}
```

It adds `checkpoints/static_synthed_v80_genN.dcp`, `checkpoints/static_routed_locked_v80_genN.dcp` and `metadata/v80-static-checkpoints.json`. Pass its `checkpoints` directory as `staticPath`.

## mkCoyoteSourceDelta

Applies a small, checked patch to the Coyote source of an accepted U280 shell, for app builds only ([design](../design/source-delta.md)).

```nix
coyote-nix.lib.mkCoyoteSourceDelta {
  inherit pkgs;
  baseSource = coyoteBase;
  candidateSource = coyoteCandidate;
  patch = ./coyote-user-project.patch;
  baseSourceId = builtins.hashString "sha256" (toString coyoteBase);
  candidateSourceId = builtins.hashString "sha256" (toString coyoteCandidate);
  patchSha256 = builtins.hashFile "sha256" ./coyote-user-project.patch;
  changedPaths = [ "scripts/cr_prjcts/cr_user.tcl.in" ];
  policy = "user-project-generation";
}
```

`changedPaths` must be sorted and equal both the patch and the full tree difference. Pass the result as `userProjectCoyoteSource`.

## mkCoyoteRegionLayout

Describes the physical regions of a V80 shell with several vFPGAs.

```nix
layout = coyote-nix.lib.mkCoyoteRegionLayout {
  inherit pkgs;
  board = "v80";
  regions = [
    {
      ranges = [ "SLICE_X84Y620:SLICE_X123Y715" ];
      clockRanges = [ "BUFGCE_DIV_X2Y0:BUFGCE_DIV_X2Y3" ];
      nocHighIds = { min = 6; max = 7; };
    }
  ];
};
```

This shows the shape, not a qualified floorplan. `ranges` must cover every site type a region uses (`SLICE`, `RAMB18`, `RAMB36`, `DSP`, `DSP58_CPLX`, `URAM288`, `URAM_CAS_DLY`). `clockRanges` takes `BUFGCE_DIV` sites, and `nocHighIds` reserves NoC IDs. One to 15 regions.

| Attribute | Meaning |
| --- | --- |
| `cmakeFlags` | `N_REGIONS`, `FPLAN_PATH` and `VALIDATE_REGION_LAYOUT`; pass to the shell and the app |
| `topology` | pass as `implementation.topology` |
| `floorplan` | the generated XDC |
| `manifest` | its JSON description |
| `description` | record in `provenance` |

Evaluation rejects malformed or overlapping regions. Whether they fit and meet timing shows only in Vivado's reports. The project must honor `N_REGIONS` and `FPLAN_PATH` and load one app per region.
