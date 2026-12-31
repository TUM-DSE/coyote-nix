# Package outputs.
q:
let
  inherit (q)
    coyote
    coyoteNixLib
    pkgs
    site
    xilplmiSparseIpiToolData
    ;
in
{
  xilplmi-sparse-ipi-tool-data = xilplmiSparseIpiToolData;

  coyote-driver-qualification =
    let
      qualification = coyoteNixLib.mkCoyoteDriverChecks {
        inherit pkgs;
        coyoteRoot = coyote;
        driverKernel = pkgs.linuxPackages.kernel;
      };
    in
    pkgs.linkFarm "coyote-driver-qualification" [
      {
        name = "namespace";
        path = qualification.namespace;
      }
      {
        name = "modules";
        path = qualification.modules;
      }
    ];

  # `nix run .#claim -- --board v80`: claim an FPGA of the site's hosts.
  claim =
    (coyoteNixLib.mkTools {
      inherit pkgs;
      coyoteRoot = coyote;
      inherit (site.lib) xilinxShareRoot;
    }).claim;
}
