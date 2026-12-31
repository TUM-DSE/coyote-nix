# `nix fmt` and checks.formatting.
{ pkgs, ... }:
{
  projectRootFile = "flake.nix";
  programs.nixfmt = {
    enable = true;
    package = pkgs.nixfmt-rfc-style;
  };
  programs.ruff-format.enable = true;
  programs.shfmt.enable = true;
  # The build stages of every Coyote image embed these scripts: reformatting
  # them would change the derivation of every image built with coyote-nix.
  settings.global.excludes = [ "nix/tools/**" ];
}
