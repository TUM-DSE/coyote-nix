# Which regions the application implements and which it keeps from the
# shell, and the check of the kept regions' evidence.
scope:
let
  inherit (scope)
    boardName
    checkedParentTopology
    implementationInputs
    lib
    rebuildRegions
    sha256Of
    writeFullImage
    ;
in
rec {
  allRegions = lib.range 0 (checkedParentTopology.regions - 1);
  checkedRebuildRegions =
    if rebuildRegions == null then
      null
    else if boardName != "v80" then
      throw "coyote-nix: rebuildRegions is supported only for V80 applications"
    else if
      !builtins.isList rebuildRegions
      || rebuildRegions == [ ]
      || !builtins.all (region: builtins.elem region allRegions) rebuildRegions
      || !builtins.all builtins.isInt rebuildRegions
      || lib.unique rebuildRegions != rebuildRegions
    then
      throw (
        lib.concatStrings [
          "coyote-nix: rebuildRegions must list distinct region indices"
          " below ${toString checkedParentTopology.regions}"
        ]
      )
    else
      lib.sort (a: b: a < b) rebuildRegions;
  checkedWriteFullImage =
    if !builtins.isBool writeFullImage then
      throw "coyote-nix: writeFullImage must be a Boolean"
    else if writeFullImage && boardName != "v80" then
      throw "coyote-nix: writeFullImage is supported only for V80 applications"
    else
      writeFullImage;
  implementedRegions = if checkedRebuildRegions == null then allRegions else checkedRebuildRegions;
  retainedRegions = builtins.filter (region: !builtins.elem region implementedRegions) allRegions;
  regionPath = region: "inst_shell/inst_dynamic/inst_user_wrapper_${toString region}";
  retainedRegionPaths = map regionPath retainedRegions;
  isRegionSelectionFlag =
    flag: builtins.match "^-D(APP_REBUILD_REGIONS|APP_WRITE_FULL_IMAGE)(:[^=]+)?=.*$" flag != null;
  regionSelectionFlags =
    lib.optionals (checkedRebuildRegions != null) [
      "-DAPP_REBUILD_REGIONS:STRING=${lib.concatMapStringsSep "," toString checkedRebuildRegions}"
    ]
    ++ lib.optionals checkedWriteFullImage [ "-DAPP_WRITE_FULL_IMAGE:BOOL=ON" ];
  retainedRegionsLinkEvidence = "reports/config_0/app_retained_regions_link_c0.json";
  retainedRegionsEvidence = "reports/config_0/app_retained_regions_c0.json";
  checkRetainedRegions = phase: summary: ''
    bash ${../../nix/tools/check-app-retained-regions.sh} "${summary}" ${phase} \
      ${sha256Of "${implementationInputs}/checkpoints/config_0/shell_routed_c0.dcp"} \
      ${lib.escapeShellArgs retainedRegionPaths}
  '';
}
