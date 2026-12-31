# Coyote's examples, the V80 A72 boot chain and the example test pieces.
q:
let
  inherit (q)
    coyote
    coyoteNixLib
    pkgs
    site
    system
    ;
in
# Coyote's examples for the site input's boards:
#   nix build .#examples.u280.hello_world      host program and bitstream
#   nix build .#examples.u280.hello_world.hw   bitstream only
#
# Building all of them takes hours, so they are not checks. Run
#   nix run .#test-examples -- [--coyote REF] [--jobs N] [--out DIR]
# to build every example and keep the results in a run directory.
pkgs.lib.optionalAttrs (system == "x86_64-linux") (
  let
    exampleSite = site.lib.mkXilinxContext { inherit pkgs system; };
    examples = coyoteNixLib.mkCoyoteExamples {
      inherit pkgs;
      site = exampleSite;
    };
  in
  {
    inherit examples;
    # The V80 A72 (APU) Linux boot chain and the PDI that starts it:
    #   nix build .#v80Apu.linux       Image, Linux DTB, initramfs
    #   nix build .#v80Apu.bootImage   example 14 + APU PDI (Vivado build)
    #   nix run .#v80Apu.bootTool      push Linux over PCIe and boot it
    #   nix build .#v80Apu.qemu.bootTest   the same against QEMU's Versal model
    #   v80Apu.mkApplication { name = "my_app"; vfpgaSource = ./vfpga; }
    #     example 14 + A72 with another vFPGA body: { hw, bootImage, software }
    #   v80Apu.mkShellBootImage { shell = <EN_APU=1 region shell>; }
    #     a reconfigurable-region shell's full image with the A72 boot chain
    v80Apu =
      let
        software = coyoteNixLib.mkCoyoteV80ApuSoftware {
          inherit pkgs;
          coyoteRoot = coyote;
        };
        xilinxShell = exampleSite.xilinxShell or null;
        bootImageTools = coyoteNixLib.mkTools {
          inherit pkgs;
          coyoteRoot = coyote;
          inherit (exampleSite) xilinxShareRoot;
          extraRuntimeInputs = pkgs.lib.optional (exampleSite ? xilinxShell) xilinxShell;
        };
      in
      software
      // {
        qemu = coyoteNixLib.mkCoyoteV80ApuQemu { inherit pkgs software; };
        mkApplication =
          args:
          coyoteNixLib.mkCoyoteV80ApuApplication (
            {
              inherit pkgs software bootImageTools;
              site = exampleSite;
            }
            // args
          );
        bootImage = coyoteNixLib.mkCoyoteV80ApuBootImage {
          inherit pkgs software;
          tools = bootImageTools;
          hw = examples.v80.apu_linux.hw;
          xilinxShell = exampleSite.xilinxShell or null;
          inherit (exampleSite.boards.v80) xilinxVersion;
        };
        # A shell built with EN_APU=1 and application reconfiguration
        # re-implements the A72 static inside the shell; its bitgen
        # leaves the same base PDI as a static build. Such shells carry
        # no R5 image unless they enable one.
        mkShellBootImage =
          {
            shell,
            r5Elf ? null,
            pname ? "${shell.pname or "coyote-v80-shell"}-a72-boot-image",
          }:
          coyoteNixLib.mkCoyoteV80ApuBootImage {
            inherit
              pkgs
              software
              r5Elf
              pname
              ;
            tools = bootImageTools;
            hw = shell;
            xilinxShell = exampleSite.xilinxShell or null;
            inherit (exampleSite.boards.v80) xilinxVersion;
          };
      };
    # What test-examples builds: <board>/<example>/<piece> for each
    # example's sw, shell, app or hw.
    exampleTests = {
      pieces = import ../nix/example-tests.nix {
        inherit (pkgs) lib;
        inherit examples;
      };
      sandboxPaths = [ exampleSite.xilinxShareRoot ];
    };
  }
)
