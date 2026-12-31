{
  description = "Reusable Nix tooling for Coyote FPGA development";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-25.11";
    flake-utils.url = "github:numtide/flake-utils";
    treefmt-nix = {
      url = "github:numtide/treefmt-nix/0d6d739a833ba9a9c93034862e4a7b061a062a1c";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    fpgahog = {
      # The 0.5.0 line that the hosts run (state v5; halalboro/fpgahog fpga),
      # plus taugoust/fpgahog#2: reservation acquire accepts missing device
      # nodes on an unbound board, and release drops locks of nodes the driver
      # removed, and enforcement/verify follow the bound Coyote driver's node
      # names (legacy coyote_fpga_* or isolated coyote_<family>_fpga_*).
      url = "github:taugoust/fpgahog/develop";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    fpga-nix = {
      # Tool-data overlays (#2) and the hot-reset root-port rescan (#4).
      url = "github:TUM-DSE/fpga-nix/develop";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-utils.follows = "flake-utils";
      inputs.fpgahog.follows = "fpgahog";
    };
    # Network-service consumers supply the private network submodule separately.
    # Images, host software and the driver packages use this Coyote.
    coyote = {
      url = "github:TUM-DSE/coyote/develop";
      flake = false;
    };
    # The site whose Xilinx installation and boards the examples are built
    # for. Override it with `inputs.coyote-nix.inputs.site.follows`.
    # Board facts with root port, rescan method, UARTs and other FPGAs
    # (doctor-cluster-xilinx #14, #15).
    site = {
      url = "github:TUM-DSE/doctor-cluster-xilinx/develop";
      inputs.flake-utils.follows = "flake-utils";
    };
  };

  outputs =
    { self, flake-utils, ... }@inputs:
    let
      coyoteNixLib = import ./nix/lib.nix inputs;
      linuxSystems = builtins.filter (
        system: builtins.match ".*-linux" system != null
      ) flake-utils.lib.defaultSystems;
    in
    flake-utils.lib.eachSystem linuxSystems (
      system:
      let
        pkgs = import inputs.nixpkgs { inherit system; };
        treefmtEval = inputs.treefmt-nix.lib.evalModule pkgs ./nix/treefmt.nix;
        # Every building block of the outputs below, by name.
        q = pkgs.lib.fix (
          q:
          inputs
          // {
            inherit
              inputs
              self
              system
              pkgs
              treefmtEval
              coyoteNixLib
              ;
            lib = pkgs.lib;
          }
          // import ./tests/fixtures.nix q
        );
      in
      {
        packages = import ./nix/packages.nix q;
        apps = import ./nix/apps.nix q;
        legacyPackages = import ./nix/legacy-packages.nix q;
        checks = import ./tests q;
        devShells.default = pkgs.mkShell {
          packages = [
            pkgs.shellcheck
            treefmtEval.config.build.wrapper
            inputs.fpgahog.packages.${system}.default
          ];
        };
        formatter = treefmtEval.config.build.wrapper;
      }
    )
    // {
      lib = coyoteNixLib;
    };
}
