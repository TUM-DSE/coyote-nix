# The V80 R5: ELF read-only data, BIF policy, boot package and the xilplmi repair.
q:
let
  inherit (q)
    fakeR5Deployment
    pkgs
    x86Check
    xilplmiSparseIpiToolData
    xilplmiVendorSources
    ;
in
{
  r5-elf-readonly-data =
    pkgs.runCommand "r5-elf-readonly-data"
      {
        nativeBuildInputs = [ (pkgs.python3.withPackages (packages: [ packages.pyelftools ])) ];
      }
      ''
        python3 -I ${./r5-elf-readonly-data.py} ${../nix/tools/check-r5-elf.py} > "$out"
      '';

  r5-bif-policy = pkgs.runCommand "r5-bif-policy" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    bash ${./r5-bif-policy.sh} ${../nix/tools/versal-r5-bif.py}
    touch $out
  '';

  ${x86Check "r5-boot-package"} =
    pkgs.runCommand "r5-boot-package-check" { nativeBuildInputs = [ pkgs.jq ]; }
      ''
        bash ${./r5-boot-package.sh} ${fakeR5Deployment}
        touch $out
      '';

  xilplmi-sparse-ipi-regression = import ./xilplmi-sparse-ipi.nix {
    inherit pkgs;
    toolData = xilplmiSparseIpiToolData;
    vendorSources = xilplmiVendorSources;
  };
}
