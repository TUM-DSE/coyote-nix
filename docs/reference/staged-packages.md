# Staged packages

`mkCoyoteShellPackage` builds a Coyote shell (`EN_PR=1`) and exports its locked checkpoint. `mkCoyoteAppPackage` builds an app against that exact shell. Each Vivado phase is its own derivation ([design](../design/builds.md#stages)).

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

| Argument | Meaning |
| --- | --- |
| `tools` | from [`mkTools`](tools.md#mktools) |
| `hwSource` | Coyote project with a seed app and an app floorplan |
| `board`, `xilinxVersion` | `"u280"` or `"v80"`, and the exact Vivado version |
| `xilinxShell` | the site's FHS shell for the Xilinx tools |
| `cmakeFlags` | shell and service settings |
| `staticPath` | static checkpoint directory (default: Coyote's `hw/checkpoints`) |
| `requiresVitisHls` | `false` for shells without HLS |
| `implementation` | the [implementation recipe](#implementation-recipe) |
| `strict` | fail the build when [validation](../design/builds.md#validation) rejects it |
| `synthesisAnalysis`, `timingOracle` | [early timing checks](#early-timing-checks) |
| `imageTools` | tools for the final bitgen stage only |
| `provenance` | JSON data recorded in `metadata/shell.json` |
| `pname`, `version` | package name and version |

coyote-nix sets `FDEV_NAME`, the `BUILD_*` flags, `EN_PR`, `EN_SHELL_PBLOCK` and `STATIC_PATH` itself. All arguments: [`lib/mkCoyoteShellPackage.nix`](../../lib/mkCoyoteShellPackage.nix).

The shell has `export.cmake`, `checkpoints/shell_routed_locked.dcp`, `bitstreams/`, `reports/` and `metadata/`.

## mkCoyoteAppPackage

```nix
coyote-nix.lib.mkCoyoteAppPackage {
  inherit pkgs tools coyoteRoot xilinxShareRoot;
  hwSource = ./app-hw;
  pname = "my-u280-app";
  shellPackage = shell;
}
```

`shellPackage` is the shell. The board and Xilinx version come from it, and `coyoteRoot` must be the shell's. The other arguments work as for the shell. All arguments: [`lib/mkCoyoteAppPackage.nix`](../../lib/mkCoyoteAppPackage.nix).

The app has only its partial images, in `bitstreams/config_0/`, with its checkpoint, reports and `metadata/`.

## Implementation recipe

| Field | Meaning |
| --- | --- |
| `resources.cores` | Vivado threads (default 8). V80 routing always uses 1. |
| `directives.{opt,place,physOpt,route,postRoutePhysOpt,finalRoute}` | Vivado directives. `"project"` (default) keeps Coyote's. |
| `enforceTiming` | reject a build that misses timing |
| `topology` | `{ configurations = 1; regions = N; }`; up to 15 regions on the V80 |
| `placementPortfolio` | V80 apps: two or three placement candidates, ranked as advice |

Changing a directive rebuilds only the stages from that phase on. See [`lib/app-package/placement-portfolio.nix`](../../lib/app-package/placement-portfolio.nix) for the portfolio's shape.

## Stages

`coyoteTwoStage.stages` of a shell or app has one derivation per stage, such as `synth`, `route` and `validate`. With the [README](../../README.md#use-it-in-a-flake) flake:

```sh
nix build .#shell.coyoteTwoStage.stages.route --option extra-sandbox-paths /share/xilinx
```

## Early timing checks

Optional shell stages that predict timing. The images never depend on them.

| Field | Meaning |
| --- | --- |
| `synthesisAnalysis.enable` | estimate setup slack after synthesis |
| `synthesisAnalysis.rejectSetupWnsBelow`, `.passSetupWnsAtLeast` | ns; `FAIL` below, `PASS` at or above (0.0, 0.5) |
| `synthesisAnalysis.maximumLogicLevels`, `.maxFanoutNets` | optional limits and report size |
| `timingOracle.rejectRqaBelow`, `.passRqaAtLeast` | Vivado QoR score, 1 to 5 (3, 4) |
| `maxPaths` (both) | report size (100) |

The gates (`synthesisGate`, `timingGate`) fail on `FAIL`. `enforce` has no effect.
