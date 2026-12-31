# coyote-nix

Nix builds and board tools for [Coyote](https://github.com/TUM-DSE/coyote) FPGA projects.

coyote-nix builds Coyote shells and applications as ordinary derivations. A shell is built once. Each application is then built against that exact shell and yields only its vFPGA partial images. It also ships the host tools that program a board and load the Coyote driver. It supports the AMD U280 and V80.

The Xilinx installation stays outside the Nix store. A site flake names its path and tool versions. The default site is [doctor-cluster-xilinx](https://github.com/TUM-DSE/doctor-cluster-xilinx). The Xilinx tool wrappers come from [fpga-nix](https://github.com/TUM-DSE/fpga-nix).

## Use it in a flake

```nix
{
  inputs = {
    coyote-nix.url = "github:TUM-DSE/coyote-nix/develop";
    nixpkgs.follows = "coyote-nix/nixpkgs";
    site.follows = "coyote-nix/site";
  };

  outputs = { nixpkgs, coyote-nix, site, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      xilinx = site.lib.mkXilinxContext { inherit pkgs system; };
      tools = coyote-nix.lib.mkTools {
        inherit pkgs;
        coyoteRoot = coyote-nix.lib.defaultCoyote;
        inherit (xilinx) xilinxShareRoot;
      };
      shell = coyote-nix.lib.mkCoyoteShell {
        inherit pkgs;
        site = xilinx;
        board = "v80";
        services.hostStreams = 2;
      };
    in {
      packages.${system} = {
        inherit shell;
        app = coyote-nix.lib.mkCoyoteApp {
          inherit shell;
          name = "my-app";
          src = ./hw; # CMakeLists.txt and vfpga_top.svh
        };
        inherit (tools) claim deploy-hw insert-driver reconfigure-app;
      };
    };
}
```

Hardware builds need the Xilinx installation in the build sandbox:

```sh
nix build .#shell -o shell --option extra-sandbox-paths /share/xilinx
nix build .#app -o app --option extra-sandbox-paths /share/xilinx
```

The shell takes hours. Each further app takes only its own build.

Coyote's own examples build the same way:

```sh
nix build github:TUM-DSE/coyote-nix/develop#examples.u280.hello_world
```

## Board tools

The board tools look up the FPGA by name in the site's board facts for the current host. Every command takes `--dry-run`, which prints what it would change without changing it.

```sh
token="$(nix run .#claim -- --board v80)"     # optional: hold the board across steps
nix run .#deploy-hw -- --board v80 shell/bitstreams/cyt_top.pdi
nix run .#reconfigure-app -- --vfpga 0 app/bitstreams/config_0/vfpga_c0_0.pdi
nix run .#claim -- release --token "$token"
```

`deploy-hw` claims the board, unloads the driver, programs the image, resets PCIe, sets hugepages and loads the driver. To run checks before the driver loads:

```sh
nix run .#deploy-hw -- --board v80 --no-driver shell/bitstreams/cyt_top.pdi
nix run .#insert-driver -- --board v80 --driver ./coyote_driver_versal.ko
```

## Documentation

- [Getting started](docs/getting-started.md)
- [Reference](docs/README.md#reference): library functions, outputs, tool flags
- [Design](docs/README.md#design): how the builds and tools work

## Development

```sh
nix flake check --option extra-sandbox-paths /share/xilinx
nix fmt
```
