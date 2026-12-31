# Flake checks, by topic.
q:
let
  inherit (q)
    invalidCoyoteDeltaRevisionEval
    invalidDeltaMismatchedBaseEval
    invalidDeltaV80AppEval
    invalidDeltaWithoutImportedStaticEval
    invalidLegacyU280StaticEval
    invalidMismatchedCoyoteAppEval
    invalidRouteSelectionEval
    invalidSynthesisAnalysisEval
    invalidTimingOracleEval
    invalidU280MultiRegionEval
    invalidUnboundedPortfolioEval
    invalidUnverifiedDeltaAppEval
    invalidV80AppRegionFlagEval
    invalidV80AppTopologyEval
    invalidV80RebuildRegionEvals
    invalidV80RegionLimitEval
    invalidV80ShellRegionFlagEval
    invalidV80StaticGenerationEval
    invalidV80TopologyEval
    mismatchedAppBoardEval
    mismatchedBootEval
    pkgs
    self
    treefmtEval
    x86Check
    ;
  lib = pkgs.lib;

  # Arguments the library must refuse at evaluation time.
  rejected = {
    inherit
      invalidCoyoteDeltaRevisionEval
      invalidDeltaMismatchedBaseEval
      invalidDeltaV80AppEval
      invalidDeltaWithoutImportedStaticEval
      invalidLegacyU280StaticEval
      invalidMismatchedCoyoteAppEval
      invalidRouteSelectionEval
      invalidSynthesisAnalysisEval
      invalidTimingOracleEval
      invalidU280MultiRegionEval
      invalidUnboundedPortfolioEval
      invalidUnverifiedDeltaAppEval
      invalidV80AppRegionFlagEval
      invalidV80AppTopologyEval
      invalidV80RegionLimitEval
      invalidV80ShellRegionFlagEval
      invalidV80StaticGenerationEval
      invalidV80TopologyEval
      mismatchedAppBoardEval
      mismatchedBootEval
      ;
  }
  // lib.listToAttrs (
    lib.imap0 (
      index: eval: lib.nameValuePair "invalidV80RebuildRegionEval${toString index}" eval
    ) invalidV80RebuildRegionEvals
  );
  accepted = lib.attrNames (lib.filterAttrs (_: eval: eval.success) rejected);
in
import ./tools.nix q
// import ./coyote-source.nix q
// import ./r5.nix q
// import ./stages.nix q
// import ./packages.nix q
// {
  ${x86Check "rejected-arguments"} =
    assert lib.assertMsg (accepted == [ ]) "invalid arguments accepted: ${toString accepted}";
    pkgs.writeText "rejected-arguments" (lib.concatLines (lib.attrNames rejected));
  formatting = treefmtEval.config.build.check self;
}
