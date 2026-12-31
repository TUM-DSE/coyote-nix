# Board packages

## mkCoyoteBoardPackages

Builds a Coyote project in one piece, shell and app together, with Coyote's own flow. Use it for what the staged packages do not cover, such as simulation projects or several configurations.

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

It returns the packages `<prefix>-<board>-synth`, `-routed` and `<prefix>-<board>` (the images) per board. The U280 also has `-elaboration` and `-static`. `projectName` names the simulation project (default `pnamePrefix`).

| Board option | Meaning |
| --- | --- |
| `xilinxVersion` | Vivado version |
| `simXilinxVersion` | also build `<prefix>-<board>-sim`, a simulation project for xdb |
| `cmakeFlags`, `appCmakeFlags`, `routedCmakeFlags`, `staticCmakeFlags`, `simCmakeFlags` | flags for all or some stages |
| `finalEnablePr` | U280: `false` writes only the full image |
| `skipIntermediateRouteCheckpoints` | U280: do not require the opt, place and phys-opt checkpoints |
| `staticBuild` | V80: also keep the static checkpoint |
| `synthesisPackage` | V80: use this synthesis stage instead of building one |
| `<stage>Pname` | rename a package, such as `synthPname` or `finalPname` |

The defaults per board are in [`lib/coyoteBoardProfiles.nix`](../../lib/coyoteBoardProfiles.nix). All options: [`lib/board-packages/`](../../lib/board-packages).

## mkCoyoteHwStagePackage

One Coyote hardware stage: configure with CMake, run commands, check the outputs, install them.

```nix
coyote-nix.lib.mkCoyoteHwStagePackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./hw;
  pname = "my-u280-stage";
  platform = "u280";
  coyotePlatform = "ultrascale";   # or "versal"
  xilinxVersion = "2023.2";
  buildCommands = [ "make project" "make bitgen" ];
  expectedPaths = [ "bitstreams/cyt_top.bit" ];
}
```

`cmakeFlags`, `preBuildSetup` and `extraInstallPhase` add to the build. `cores` sets the Vivado threads (8). `extraAttrs` adds derivation attributes. See [`lib/mkCoyoteHwStagePackage.nix`](../../lib/mkCoyoteHwStagePackage.nix).

## mkCoyoteV80StaticCheckpointPackage

Gives a custom V80 static build the checkpoint names Coyote's V80 flow expects.

```nix
coyote-nix.lib.mkCoyoteV80StaticCheckpointPackage {
  inherit pkgs;
  staticPackage = customV80Static;
  pcieGeneration = 5;   # 4 or 5
}
```

Pass its `checkpoints` directory as `staticPath`.

## mkCoyoteRegionLayout

Describes the regions of a V80 shell with several vFPGAs.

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

This shows the shape, not a working floorplan. Pass `layout.cmakeFlags` to the shell and the app, and `layout.topology` as `implementation.topology`. Evaluation rejects overlapping regions. Only Vivado shows whether they fit. See [`lib/mkCoyoteRegionLayout.nix`](../../lib/mkCoyoteRegionLayout.nix).

## mkCoyoteSourceDelta

Lets the apps of an accepted U280 shell use a checked patch of its Coyote source. See [`lib/mkCoyoteSourceDelta.nix`](../../lib/mkCoyoteSourceDelta.nix).
