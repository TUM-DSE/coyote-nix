# The requested boards, with their profile defaults, and their packages.
scope:
let
  inherit (scope)
    boards
    lib
    mkU280Packages
    mkV80Packages
    ;
in
rec {
  boardDefaults = import ../coyoteBoardProfiles.nix;

  normalizeBoard =
    name: cfg:
    (boardDefaults.${name} or (throw "coyote-nix: unsupported Coyote board flow: ${name}")) // cfg;

  enabledBoards = lib.filterAttrs (_name: cfg: cfg.enable or true) boards;

  boardPackages = lib.mapAttrsToList (
    name: cfg:
    let
      board = normalizeBoard name cfg;
    in
    if board.staticShell or false then mkU280Packages board else mkV80Packages board
  ) enabledBoards;
}
