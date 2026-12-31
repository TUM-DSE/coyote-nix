# The shell the application links against: its contract, topology and
# metadata, and the check every stage runs on it.
scope:
let
  inherit (scope)
    board
    pkgs
    shellPackage
    ;
in
rec {
  lib = pkgs.lib;
  # Script fragments, as Nix strings so long lines keep their text:
  # "$(sha256sum FILE | cut -d ' ' -f 1)" and "$(jq -r 'FILTER' FILE)".
  sha256Of = file: ''"$(sha256sum ${file} | cut -d ' ' -f 1)"'';
  jqRaw = filter: file: ''"$(jq -r '${filter}' ${file})"'';
  shellMetadata = "${shellPackage}/metadata/shell.json";
  outShellMetadata = ''"$out/metadata/shell.json"'';
  shellMetadataMissing = lib.concatStrings [
    "[ ! -f ${shellPackage}/metadata/shell.json ]"
    " || [ ! -f ${shellPackage}/metadata/compatibility-id ]"
  ];
  shellMetadataMissingError = lib.concatStrings [
    "ERROR: shell package does not contain coyote-nix compatibility metadata:"
    " ${shellPackage}"
  ];
  initialConfigurationReference = ''"$out/metadata/initial-configuration-reference.json"'';
  artifactManifestSha256 = lib.concatStrings [
    ''"$(jq -cS '.' "$out/metadata/artifacts.json"''
    " | sha256sum | cut -d ' ' -f 1)\""
  ];
  anyProtectedStaticDifference = lib.concatStrings [
    "([.partitionPins.identical, .protectedStatic.placement.identical,"
    " .protectedStatic.routing.identical] | any(. == false))"
  ];
  malformedIntegrityEvidence = lib.concatStrings [
    "ERROR: malformed protected-static integrity evidence or wrong shell input:"
    " $gate"
  ];
  shellContract =
    if shellPackage ? coyoteTwoStage then
      shellPackage.coyoteTwoStage
    else
      throw "coyote-nix: mkCoyoteAppPackage requires a shell from mkCoyoteShellPackage";
  checkedShellContract =
    if (shellContract.kind or null) == "shell" && (shellContract.enPr or false) then
      shellContract
    else
      throw "coyote-nix: mkCoyoteAppPackage requires an EN_PR shell contract";
  parentTopology =
    shellContract.topology or {
      configurations = 1;
      regions = 1;
    };
  checkedParentTopology =
    if
      !(builtins.isAttrs parentTopology)
      ||
        builtins.attrNames parentTopology != [
          "configurations"
          "regions"
        ]
      || parentTopology.configurations != 1
      || !builtins.isInt parentTopology.regions
      || parentTopology.regions < 1
      || parentTopology.regions > 15
    then
      throw "coyote-nix: application requires a shell with one configuration and 1..15 regions"
    else if shellContract.board != "v80" && parentTopology.regions != 1 then
      throw "coyote-nix: multi-region applications are supported only on V80"
    else
      parentTopology;
  boardName =
    if board == null then
      checkedShellContract.board
    else if board == checkedShellContract.board then
      board
    else
      throw (
        lib.concatStrings [
          "coyote-nix: requested app board ${board} does not match"
          " shell board ${checkedShellContract.board}"
        ]
      );

  boardProfiles = import ../coyoteBoardProfiles.nix;
  boardProfile =
    boardProfiles.${boardName}
      or (throw "coyote-nix: mkCoyoteAppPackage supports only u280 and v80, not ${boardName}");
  xilinxVersion = checkedShellContract.xilinxVersion;
  validateShellPackage = ''
    if [ ! -f ${shellPackage}/export.cmake ]; then
      echo "ERROR: shell package does not contain export.cmake: ${shellPackage}" >&2
      exit 1
    fi
    if [ ! -f ${shellPackage}/checkpoints/shell_routed_locked.dcp ]; then
      echo "ERROR: shell package does not contain shell_routed_locked.dcp: ${shellPackage}" >&2
      exit 1
    fi
    if ${shellMetadataMissing}; then
      echo "${shellMetadataMissingError}" >&2
      exit 1
    fi

    jq -e \
      --arg board '${boardProfile.board}' \
      --arg architecture '${boardProfile.fpgaArchitecture}' \
      --arg xilinxVersion '${xilinxVersion}' \
      '.kind == "coyote-shell"
       and .board == $board
       and .fpgaArchitecture == $architecture
       and .xilinxVersion == $xilinxVersion
       and .flow.enPr == true
       and .topology.configurations == 1
       and .topology.regions == ${toString checkedParentTopology.regions}
       and .applicationTopology.regionCount == ${toString checkedParentTopology.regions}' \
      ${shellPackage}/metadata/shell.json >/dev/null

    expected_export_sha256=${jqRaw ".compatibility.exportCmakeSha256" shellMetadata}
    actual_export_sha256="$(sha256sum ${shellPackage}/export.cmake | cut -d ' ' -f 1)"
    expected_locked_sha256=${jqRaw ".compatibility.shellRoutedLockedDcpSha256" shellMetadata}
    actual_locked_sha256=${sha256Of "${shellPackage}/checkpoints/shell_routed_locked.dcp"}
    expected_compatibility_id="$(jq -r '.compatibility.id' ${shellPackage}/metadata/shell.json)"
    actual_compatibility_id="$(tr -d '\n' < ${shellPackage}/metadata/compatibility-id)"

    if [ "$expected_export_sha256" != "$actual_export_sha256" ] \
      || [ "$expected_locked_sha256" != "$actual_locked_sha256" ] \
      || [ "$expected_compatibility_id" != "$actual_compatibility_id" ]; then
      echo "ERROR: shell compatibility metadata does not match packaged shell artifacts" >&2
      exit 1
    fi
    ${lib.optionalString (boardName == "v80") ''
      bash ${../../nix/tools/prepare-app-shell-inputs.sh} validate ${shellPackage}
    ''}
  '';
}
