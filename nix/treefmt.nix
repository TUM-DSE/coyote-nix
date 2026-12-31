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
  # Nix lines stay within 100 characters (nixfmt does not break every line).
  # lib/ builds the image stages; its long lines are mostly in the stage
  # scripts, and rewrapping them would change every image derivation.
  settings.formatter.nix-line-length = {
    command = pkgs.writeShellScriptBin "nix-line-length" ''
      exec ${pkgs.gawk}/bin/awk \
        'length > 100 { print FILENAME ":" FNR ": longer than 100"; bad = 1 } END { exit bad }' "$@"
    '';
    includes = [ "*.nix" ];
    excludes = [ "lib/**" ];
    priority = 1;
  };
}
