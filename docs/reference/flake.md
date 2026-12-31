# Flake

## lib

The flake's `lib` fills in defaults that direct importers of `./lib` must pass:

- `mkTools`: fpga-nix, fpgahog and the site input's board facts.
- `mkCoyoteShell`, `mkCoyoteExamples`, `mkCoyoteV80ApuApplication`: the pinned Coyote, and tools for the given site.
- `mkCoyoteDriverPackage(s)`, `mkCoyoteDriverChecks`: the pinned Coyote as driver source, and the isolated driver.

It also has `defaultCoyote` (the pinned Coyote source), `mkApp drv bin` (a flake app for `drv/bin/<bin>`) and `mkCoyoteSourceChecks { pkgs, coyoteRoot; }` (device-free checks of a Coyote source). See [`nix/lib.nix`](../../nix/lib.nix).

To build with the Coyote that coyote-nix tests, follow its input:

```nix
coyote.follows = "coyote-nix/coyote";
```

## Outputs

| Output | Meaning |
| --- | --- |
| `packages.claim`, `apps.claim` | `claim` for the default site's hosts |
| `packages.coyote-driver-qualification` | driver checks of the pinned driver |
| `apps.test-examples` | build every Coyote example; `--help` lists the options |
| `legacyPackages.examples` | [Coyote examples](shells-and-apps.md#coyote-examples) |
| `legacyPackages.v80Apu` | [A72](r5-and-apu.md#a72) software and boot images |

## Inputs

| Input | Pin |
| --- | --- |
| `coyote` | TUM-DSE/coyote `develop`: images, host software and driver |
| `site` | doctor-cluster-xilinx `develop`; replace it with `inputs.coyote-nix.inputs.site.follows` |
| `fpga-nix`, `fpgahog` | their `develop` branches |
| `nixpkgs` | `nixos-25.11` |
