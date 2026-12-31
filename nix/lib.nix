# The library output: lib/ with the pinned Coyote, the driver source, the
# fpga-nix tools, fpgahog and the site input's facts as defaults.
{
  coyote,
  coyoteDriver,
  fpga-nix,
  fpgahog,
  site,
  ...
}:
let
  baseLib = import ../lib;
  withSiteDefaults =
    function: args:
    let
      coyoteRoot = args.coyoteRoot or coyote;
    in
    function (
      {
        inherit coyoteRoot;
        tools = coyoteNixLib.mkTools {
          inherit (args) pkgs;
          inherit coyoteRoot;
          inherit (args.site) xilinxShareRoot;
          boardFacts = args.site.hosts or null;
        };
      }
      // args
    );
  coyoteNixLib = baseLib // {
    mkTools =
      args:
      baseLib.mkTools (
        {
          fpgaNixLib = fpga-nix.lib;
          fpgahogPackage = fpgahog.packages.${args.pkgs.stdenv.hostPlatform.system}.default;
          # The site input's facts; override the site with
          # `inputs.coyote-nix.inputs.site.follows` or pass boardFacts.
          boardFacts = site.lib.hosts or null;
        }
        // args
      );
    mkCoyoteDevShell =
      args:
      baseLib.mkCoyoteDevShell (
        {
          fpgahogPackage = fpgahog.packages.${args.pkgs.stdenv.hostPlatform.system}.default;
        }
        // args
      );
    # These default to the pinned Coyote and to tools built for the given
    # site.
    mkCoyoteShell = withSiteDefaults baseLib.mkCoyoteShell;
    mkCoyoteExamples = withSiteDefaults baseLib.mkCoyoteExamples;
    mkCoyoteV80ApuApplication = withSiteDefaults baseLib.mkCoyoteV80ApuApplication;
    defaultCoyote = coyote;
    defaultCoyoteRevision = coyote.rev;
    defaultDriverSource = coyoteDriver;
    defaultDriverRevision = coyoteDriver.rev;
    # The flake API builds the isolated per-platform driver by default
    # (coyote_driver_versal, coyote_driver_ultrascale_plus); pass
    # driverVariant = "legacy" for coyote_driver.
    mkCoyoteDriverPackage =
      args:
      baseLib.mkCoyoteDriverPackage (
        {
          driverSource = coyoteDriver;
          driverVariant = args.targetPlatform;
        }
        // args
      );
    mkCoyoteDriverPackages =
      args:
      baseLib.mkCoyoteDriverPackages (
        {
          driverSource = coyoteDriver;
          driverVariant = combo: combo.targetPlatform;
        }
        // args
      );
    mkCoyoteDriverChecks =
      args: baseLib.mkCoyoteDriverChecks ({ driverSource = coyoteDriver; } // args);
  };
in
coyoteNixLib
