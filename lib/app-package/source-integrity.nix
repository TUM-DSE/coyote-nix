# Protected-static gates of a verified source delta at link, place and
# route.
scope:
let
  inherit (scope)
    boardProfile
    checkedUserProjectDelta
    lib
    mkProtectedStaticIntegrityGate
    requirePrVerify
    shellPackage
    xilinxVersion
    ;
in
rec {
  sourceDeltaReferenceContractId = builtins.hashString "sha256" (
    builtins.unsafeDiscardStringContext (toString shellPackage)
  );
  mkAppSourceIntegrity =
    phase: candidateCheckpoint:
    if checkedUserProjectDelta == null then
      null
    else
      mkProtectedStaticIntegrityGate {
        inherit phase;
        board = boardProfile // {
          inherit xilinxVersion;
        };
        referenceCheckpoint = "${shellPackage}/checkpoints/shell_routed_locked.dcp";
        inherit candidateCheckpoint;
        referenceContract = "${shellPackage}/metadata/shell.json";
        referenceContractId = sourceDeltaReferenceContractId;
        partitionPaths = [ "inst_shell/inst_dynamic/inst_user_wrapper_0" ];
        reportDirectory = "reports/config_0/source-delta-${phase}";
        requirePrVerify = requirePrVerify;
      };
  configCheckpoint = name: "checkpoints/config_0/${name}";
  linkSourceIntegrity = mkAppSourceIntegrity "link" (configCheckpoint "shell_linked_c0.dcp");
  placeSourceIntegrity = mkAppSourceIntegrity "place" (configCheckpoint "shell_phys_opted_c0.dcp");
  routeSourceIntegrity = mkAppSourceIntegrity "route" (
    configCheckpoint "shell_routed_unvalidated_c0.dcp"
  );
  appSourceIntegrityGates = lib.optionals (checkedUserProjectDelta != null) [
    linkSourceIntegrity
    placeSourceIntegrity
    routeSourceIntegrity
  ];
  effectiveLinkIntegrityExpectedPaths =
    if checkedUserProjectDelta == null then
      [
        "reports/config_0/app_link_partition_pins_c0.json"
        "reports/config_0/app_link_integrity_c0.json"
      ]
    else
      linkSourceIntegrity.expectedPaths;
}
