# Library packages: driver variants, the subdivision reference and the examples.
q:
let
  inherit (q)
    coyoteNixLib
    pkgs
    x86Check
    ;
in
{
  ${x86Check "subdivision-reference"} = import ./subdivision-reference.nix {
    inherit pkgs;
    coyoteLib = coyoteNixLib;
  };

  ${x86Check "driver-package-variants"} = import ./driver-package-variants.nix {
    inherit pkgs;
    flakeLib = coyoteNixLib;
  };

  ${x86Check "examples"} = import ./examples.nix { inherit pkgs coyoteNixLib; };
}
