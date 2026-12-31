# coyote-nix documentation

Start with [getting started](getting-started.md).

## Reference

Each page lists the arguments that projects set. The argument list at the top of each file in [`lib/`](../lib) has the rest.

- [Shells and apps](reference/shells-and-apps.md): `mkCoyoteShell`, `mkCoyoteApp`, Coyote examples
- [Staged packages](reference/staged-packages.md): `mkCoyoteShellPackage`, `mkCoyoteAppPackage`
- [Board packages](reference/board-packages.md): `mkCoyoteBoardPackages`, `mkCoyoteHwStagePackage`, V80 static checkpoints, region layouts
- [Tools](reference/tools.md): `mkTools`, board tools, `mkCoyoteDevShell`, drivers
- [R5 and A72](reference/r5-and-apu.md): V80 processor software
- [Flake](reference/flake.md): outputs and inputs

## Design

- [Builds](design/builds.md): stages, validation, shell compatibility
- [Boards](design/boards.md): what the board tools check
