# Flake outputs

## lib

`coyote-nix.lib` holds every function in these pages. Compared with `import ./lib`, the flake versions fill in defaults:

| Function | Flake default |
| --- | --- |
| `mkTools` | `fpgaNixLib`, `fpgahogPackage`, `boardFacts` (the site input's `lib.hosts`) |
| `mkCoyoteDevShell` | `fpgahogPackage` |
| `mkCoyoteShell`, `mkCoyoteExamples`, `mkCoyoteV80ApuApplication` | `coyoteRoot` (the pinned Coyote) and `tools` for the given site |
| `mkCoyoteDriverPackage(s)`, `mkCoyoteDriverChecks` | `driverSource` (the pinned Coyote) and the isolated driver variant |

It also has:

| Attribute | Meaning |
| --- | --- |
| `defaultCoyote`, `defaultCoyoteRevision` | the pinned Coyote source and its revision |
| `defaultDriverSource`, `defaultDriverRevision` | the driver source, the same Coyote |
| `mkApp drv bin` | a flake app for `drv/bin/<bin>` |
| `mkCoyoteSourceChecks { pkgs, coyoteRoot; }` | device-free checks of a Coyote source: control rendering on both boards, simulations of generic blocks, host API compilation. The `coyote-*` checks of this flake. |
| `coyoteExamples` | the example table of `lib/coyoteExamples.nix` |

To build with the Coyote that coyote-nix tests, follow its input:

```nix
coyote.follows = "coyote-nix/coyote";
```

The flake checks test this pin. They do not build hardware with it.

## Packages and apps

| Output | Meaning |
| --- | --- |
| `packages.claim`, `apps.claim` | `claim` for the default site's hosts |
| `packages.coyote-driver-qualification` | [driver checks](drivers.md#mkcoyotedriverchecks) of the pinned driver |
| `packages.xilplmi-sparse-ipi-tool-data` | a Vivado 2025.1 tool-data overlay with the xilplmi sparse-IPI fix, for `mkTools`' `toolDataOverlay`. It reads the vendor sources from the site's installation. |
| `apps.test-examples` | build every example and keep the results; `--only REGEX`, `--synth-only`, `--jobs N`, `--out DIR`, `--coyote REF` |
| `legacyPackages.examples` | [Coyote examples](shells-and-apps.md#coyote-examples) |
| `legacyPackages.v80Apu` | [V80 A72](r5-and-apu.md#v80-a72) software and boot images |
| `legacyPackages.exampleTests` | the pieces `test-examples` builds |
| `devShells.default` | shellcheck, the formatter and fpgahog |
| `formatter` | treefmt (`nix fmt`) |

## Inputs

| Input | Pin |
| --- | --- |
| `coyote` | TUM-DSE/coyote `develop`, for images, host software and the driver |
| `site` | doctor-cluster-xilinx `develop`; replace with `inputs.coyote-nix.inputs.site.follows` |
| `fpga-nix`, `fpgahog` | their `develop` branches |
| `nixpkgs` | `nixos-25.11` |

## Checks

`nix flake check --option extra-sandbox-paths /share/xilinx` evaluates the shell and app graphs, tests the tools and policies with fixtures, runs the Coyote source checks and checks formatting. None builds an FPGA image or needs a board.
