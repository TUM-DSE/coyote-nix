# coyote-nix documentation

Start with [getting started](getting-started.md): add coyote-nix to a flake, build a shell and an app, load them on a board.

## Reference

- [Shells and apps](reference/shells-and-apps.md): `mkCoyoteShell`, `mkCoyoteApp`, services, Coyote examples
- [Staged packages](reference/staged-packages.md): `mkCoyoteShellPackage`, `mkCoyoteAppPackage`, stages and outputs
- [Board flow and sources](reference/board-packages.md): `mkCoyoteBoardPackages`, `mkCoyoteHwStagePackage`, static checkpoints, source deltas, region layouts
- [Tools and dev shells](reference/tools.md): `mkTools`, `mkCoyoteDevShell`, board tool flags, board facts
- [Drivers](reference/drivers.md): driver packages and checks
- [R5 and A72](reference/r5-and-apu.md): R5 firmware and boot images, V80 A72 software
- [Flake outputs](reference/flake.md): what this flake exports and pins

## Design

- [Staged implementation](design/staged-implementation.md)
- [Validation and timing](design/validation.md)
- [Shell compatibility](design/shell-compatibility.md)
- [Partial region rebuilds](design/region-rebuilds.md)
- [Verified source deltas](design/source-delta.md)
- [Board deployment](design/deployment.md)
- [Driver variants](design/drivers.md)
- [R5 boot composition](design/r5-boot.md)
