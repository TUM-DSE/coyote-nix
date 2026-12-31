# App outputs.
q:
let
  inherit (q)
    fpgahog
    pkgs
    self
    system
    ;
in
{
  claim = {
    type = "app";
    program = "${self.packages.${system}.claim}/bin/claim";
    meta.description = "Claim an FPGA with fpgahog for several deployments";
  };

  test-examples = {
    type = "app";
    meta.description = "Build all Coyote examples and keep the results";
    program = pkgs.lib.getExe (
      pkgs.writeShellApplication {
        name = "test-examples";
        runtimeInputs = [ pkgs.python3 ];
        text = ''
          export COYOTE_NIX_FLAKE="''${COYOTE_NIX_FLAKE:-path:${self}}"
          exec python3 ${../nix/tools/test-examples.py} "$@"
        '';
      }
    );
  };
}
