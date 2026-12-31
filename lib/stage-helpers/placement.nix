# Placement diagnosis and recommendation from a stage's reports.
scope:
let
  inherit (scope)
    lib
    pkgs
    ;
in
rec {
  placementDiagnosisTool = ../../nix/tools/coyote-placement-diagnosis.py;

  mkPlacementDiagnosis =
    {
      pname,
      stage,
      reportDirectory,
      reportSuffix,
      strategy,
      candidateId ? null,
    }:
    let
      strategyFile = pkgs.writeText "${pname}-strategy.json" (builtins.toJSON strategy);
      candidateArgs = lib.escapeShellArgs (
        lib.optionals (candidateId != null) [
          "--candidate-id"
          candidateId
        ]
      );
    in
    pkgs.runCommand pname { nativeBuildInputs = [ pkgs.python3 ]; } ''
      mkdir -p "$out/metadata"
      ${pkgs.python3}/bin/python ${placementDiagnosisTool} normalize \
        ${stage} ${lib.escapeShellArg reportDirectory} ${lib.escapeShellArg reportSuffix} \
        ${strategyFile} "$out/metadata/diagnosis.json" \
        ${candidateArgs}
      ln -s ${stage} "$out/place-stage"
    '';

  mkPlacementRecommendation =
    {
      pname,
      diagnoses,
      policy,
    }:
    let
      count = builtins.length diagnoses;
      checkedDiagnoses =
        if count >= 2 && count <= 3 then
          diagnoses
        else
          throw "coyote-nix: placement recommendation requires two or three diagnoses";
      policyFile = pkgs.writeText "${pname}-policy.json" (builtins.toJSON policy);
    in
    pkgs.runCommand pname { nativeBuildInputs = [ pkgs.python3 ]; } ''
      mkdir -p "$out/metadata" "$out/candidates"
      ${pkgs.python3}/bin/python ${placementDiagnosisTool} recommend \
        ${policyFile} "$out/metadata/recommendation.json" \
        ${lib.concatMapStringsSep " " (
          diagnosis: lib.escapeShellArg "${diagnosis}/metadata/diagnosis.json"
        ) checkedDiagnoses}
      ${lib.concatImapStringsSep "\n" (index: diagnosis: ''
        ln -s ${diagnosis} "$out/candidates/${toString index}"
      '') checkedDiagnoses}
    '';
}
