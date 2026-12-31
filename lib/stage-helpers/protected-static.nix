# The protected-static integrity gate: a candidate checkpoint keeps the
# reference's static placement, routing and partition pins.
scope:
let
  inherit (scope)
    coyoteSourceDelta
    lib
    ;
in
rec {
  protectedStaticIntegrityTool = ../../nix/tools/coyote-protected-static-integrity.tcl;

  mkProtectedStaticIntegrityGate =
    {
      phase,
      board,
      referenceCheckpoint,
      candidateCheckpoint,
      referenceContract,
      referenceContractId,
      partitionPaths,
      reportDirectory ? "reports/source-delta-${phase}",
      expectedReferenceCheckpointSha256 ? null,
      requirePrVerify ? true,
    }:
    let
      validPhase = builtins.elem phase [
        "link"
        "place"
        "route"
      ];
      isSha256 = value: builtins.isString value && builtins.match "[0-9a-f]{64}" value != null;
      relativePathPattern = "[A-Za-z0-9._+-]+(/[A-Za-z0-9._+-]+)*";
      isCanonicalRelativePath =
        value: builtins.isString value && builtins.match relativePathPattern value != null;
      isContextBoundPath =
        value:
        builtins.isPath value
        || lib.isDerivation value
        || (builtins.isString value && builtins.attrNames (builtins.getContext value) != [ ]);
      canonicalPartitionPaths =
        if builtins.isList partitionPaths then lib.sort builtins.lessThan partitionPaths else [ ];
      outputDirectory = reportDirectory;
      gatePath = "${outputDirectory}/gate.json";
      evidenceFiles = [
        "reference-partition-pins.tsv"
        "candidate-partition-pins.tsv"
        "reference-static-placement.tsv"
        "candidate-static-placement.tsv"
        "reference-static-routing.tsv"
        "candidate-static-routing.tsv"
      ];
      expectedPaths = [ gatePath ] ++ map (name: "${outputDirectory}/${name}") evidenceFiles;
      artifacts = [
        {
          role = "${phase}-protected-static-integrity";
          path = gatePath;
        }
      ]
      ++ map (name: {
        role = "${phase}-protected-static-${lib.removeSuffix ".tsv" name}";
        path = "${outputDirectory}/${name}";
      }) evidenceFiles;
      checked =
        if coyoteSourceDelta == null then
          throw (
            lib.concatStrings [
              "coyote-nix: protected-static source-delta integrity"
              " requires a verified source delta"
            ]
          )
        else if !validPhase then
          throw "coyote-nix: protected-static integrity supports only link, place, and route"
        else if !isSha256 referenceContractId then
          throw (
            lib.concatStrings [
              "coyote-nix: protected-static integrity referenceContractId"
              " must be a lowercase SHA-256 digest"
            ]
          )
        else if
          expectedReferenceCheckpointSha256 != null && !isSha256 expectedReferenceCheckpointSha256
        then
          throw (
            lib.concatStrings [
              "coyote-nix: protected-static integrity reference checkpoint hash"
              " must be a lowercase SHA-256 digest"
            ]
          )
        else if
          !builtins.all isContextBoundPath [
            referenceCheckpoint
            referenceContract
          ]
        then
          throw (
            lib.concatStrings [
              "coyote-nix: protected-static integrity reference inputs"
              " must be immutable Nix paths"
            ]
          )
        else if !isCanonicalRelativePath candidateCheckpoint then
          throw (
            lib.concatStrings [
              "coyote-nix: protected-static integrity candidateCheckpoint"
              " must be a canonical relative path"
            ]
          )
        else if !isCanonicalRelativePath reportDirectory then
          throw (
            lib.concatStrings [
              "coyote-nix: protected-static integrity reportDirectory"
              " must be a canonical relative path"
            ]
          )
        else if
          !builtins.isList partitionPaths
          || partitionPaths == [ ]
          || partitionPaths != canonicalPartitionPaths
          || partitionPaths != lib.unique partitionPaths
          || !builtins.all isCanonicalRelativePath partitionPaths
        then
          throw (
            lib.concatStrings [
              "coyote-nix: protected-static integrity requires canonical, unique,"
              " sorted partition paths"
            ]
          )
        else
          true;
      verificationCommand = ''
        expected_reference_checkpoint_sha256=$(sha256sum ${referenceCheckpoint} | cut -d ' ' -f 1)
        expected_reference_contract_sha256=$(sha256sum ${referenceContract} | cut -d ' ' -f 1)
        expected_candidate_checkpoint_sha256=$(sha256sum "$build_dir/${candidateCheckpoint}" |
          cut -d ' ' -f 1)
        ${lib.optionalString (expectedReferenceCheckpointSha256 != null) ''
          if [ "$expected_reference_checkpoint_sha256" != \
            ${lib.escapeShellArg expectedReferenceCheckpointSha256} ]; then
            echo "ERROR: protected-static reference checkpoint differs from its declared hash" >&2
            exit 1
          fi
        ''}
        jq -e \
          --argjson requirePrVerify ${lib.boolToString requirePrVerify} \
          --arg expectedReferenceCheckpointSha256 "$expected_reference_checkpoint_sha256" \
          --arg expectedReferenceContractSha256 "$expected_reference_contract_sha256" \
          --arg expectedCandidateCheckpointSha256 "$expected_candidate_checkpoint_sha256" \
          --arg phase ${lib.escapeShellArg phase} \
          --arg board ${lib.escapeShellArg board.board} \
          --arg architecture ${lib.escapeShellArg board.fpgaArchitecture} \
          --arg part ${lib.escapeShellArg board.fpgaPart} \
          --arg xilinxVersion ${lib.escapeShellArg board.xilinxVersion} \
          --arg baseSourceId ${lib.escapeShellArg coyoteSourceDelta.base.sourceId} \
          --arg candidateSourceId ${lib.escapeShellArg coyoteSourceDelta.candidate.sourceId} \
          --arg effectiveSourceId ${lib.escapeShellArg coyoteSourceDelta.effectiveSourceId} \
          --arg deltaContractId ${lib.escapeShellArg coyoteSourceDelta.contractId} \
          --arg expectedReferenceContractId ${lib.escapeShellArg referenceContractId} \
          --argjson partitionPaths ${lib.escapeShellArg (builtins.toJSON partitionPaths)} \
          '
            .schemaVersion == 1
            and .api == "coyote-nix.protected-static-integrity/v1"
            and .kind == "coyote-protected-static-integrity"
            and .failClosed == $requirePrVerify
            and (.outcome == "accepted" or (!$requirePrVerify and .outcome == "rejected"))
            and .phase == $phase
            and .board == $board
            and .fpgaArchitecture == $architecture
            and .fpgaPart == $part
            and .vivadoVersion == $xilinxVersion
            and .partitionPaths == $partitionPaths
            and .reference.contractId == $expectedReferenceContractId
            and .reference.baseCoyoteSourceId == $baseSourceId
            and .reference.checkpointSha256 == $expectedReferenceCheckpointSha256
            and .reference.contractSha256 == $expectedReferenceContractSha256
            and .candidate.checkpointSha256 == $expectedCandidateCheckpointSha256
            and .candidate.candidateCoyoteSourceId == $candidateSourceId
            and .candidate.effectiveCoyoteSourceId == $effectiveSourceId
            and .candidate.sourceDeltaContractId == $deltaContractId
            and (.reference.checkpointSha256 | test("^[0-9a-f]{64}$"))
            and (.reference.contractSha256 | test("^[0-9a-f]{64}$"))
            and (.candidate.checkpointSha256 | test("^[0-9a-f]{64}$"))
            and (.reasons | type == "array" and all(.[]; type == "string"))
            and (.partitionPins | type == "object")
            and (.partitionPins.identical | type == "boolean")
            and (.partitionPins.reference | type == "object")
            and (.partitionPins.candidate | type == "object")
            and (.protectedStatic.placement | type == "object")
            and (.protectedStatic.placement.identical | type == "boolean")
            and (.protectedStatic.placement.reference | type == "object")
            and (.protectedStatic.placement.candidate | type == "object")
            and (.protectedStatic.routing | type == "object")
            and (.protectedStatic.routing.identical | type == "boolean")
            and (.protectedStatic.routing.reference | type == "object")
            and (.protectedStatic.routing.candidate | type == "object")
            and (if .outcome == "accepted"
              then .reasons == []
                and .partitionPins.identical == true
                and .protectedStatic.placement.identical == true
                and .protectedStatic.routing.identical == true
              else !$requirePrVerify and (.reasons | length > 0)
              end)
            and ($requirePrVerify == false or .partitionPins.identical == true)
            and ($requirePrVerify == false or .partitionPins.reference == .partitionPins.candidate)
            and .partitionPins.reference.objectCount > 0
            and .partitionPins.reference.physicalLocationCount > 0
            and .partitionPins.reference.pblockSiteCount > 0
            and ($requirePrVerify == false or .protectedStatic.placement.identical == true)
            and ($requirePrVerify == false
              or .protectedStatic.placement.reference == .protectedStatic.placement.candidate)
            and .protectedStatic.placement.reference.objectCount > 0
            and ($requirePrVerify == false or .protectedStatic.routing.identical == true)
            and ($requirePrVerify == false
              or .protectedStatic.routing.reference == .protectedStatic.routing.candidate)
            and .protectedStatic.routing.reference.objectCount > 0
            and (.evidence | type == "array" and length == 6)
            and all(.evidence[]; type == "object"
              and (.role | type == "string")
              and (.path | type == "string")
              and (.sha256 | type == "string"))
            and ([.evidence[].role] | unique | length) == 6
            and ([.evidence[].path] | sort) == [
              "candidate-partition-pins.tsv",
              "candidate-static-placement.tsv",
              "candidate-static-routing.tsv",
              "reference-partition-pins.tsv",
              "reference-static-placement.tsv",
              "reference-static-routing.tsv"
            ]
            and all(.evidence[];
              (.sha256 | test("^[0-9a-f]{64}$"))
              and (.path | test("^[a-z-]+\\.tsv$")))
          ' "$build_dir/${gatePath}" >/dev/null || {
            echo "ERROR: malformed or mismatched protected-static integrity evidence:" \
              "$build_dir/${gatePath}" >&2
            exit 1
          }
        if [ "$(jq -r '.outcome' "$build_dir/${gatePath}")" = rejected ]; then
          echo "WARNING: protected-static compatibility verification rejected ${phase}:" >&2
          jq -r '.reasons[] | "  - " + .' "$build_dir/${gatePath}" >&2
        fi
        while IFS=$'\t' read -r evidence_path expected_sha256; do
          actual_sha256="$(sha256sum "$build_dir/${outputDirectory}/$evidence_path" |
            cut -d ' ' -f 1)"
          if [ "$actual_sha256" != "$expected_sha256" ]; then
            echo "ERROR: protected-static integrity evidence hash mismatch: $evidence_path" >&2
            exit 1
          fi
        done < <(jq -r '.evidence[] | [.path, .sha256] | @tsv' "$build_dir/${gatePath}")
      '';
    in
    assert checked;
    assert builtins.isBool requirePrVerify;
    {
      inherit
        artifacts
        expectedPaths
        gatePath
        outputDirectory
        verificationCommand
        ;
      command = ''
        vivado -mode tcl -source ${protectedStaticIntegrityTool} -notrace -tclargs \
          ${lib.escapeShellArg phase} \
          ${lib.escapeShellArg (toString referenceCheckpoint)} \
          "$build_dir/${candidateCheckpoint}" \
          ${lib.escapeShellArg (toString referenceContract)} \
          "$build_dir/${outputDirectory}" \
          ${lib.escapeShellArg board.board} \
          ${lib.escapeShellArg board.fpgaArchitecture} \
          ${lib.escapeShellArg board.fpgaPart} \
          ${lib.escapeShellArg board.xilinxVersion} \
          ${lib.escapeShellArg referenceContractId} \
          ${lib.escapeShellArg coyoteSourceDelta.base.sourceId} \
          ${lib.escapeShellArg coyoteSourceDelta.candidate.sourceId} \
          ${lib.escapeShellArg coyoteSourceDelta.effectiveSourceId} \
          ${lib.escapeShellArg coyoteSourceDelta.contractId} \
          ${lib.escapeShellArg (if requirePrVerify then "1" else "0")} \
          ${lib.concatMapStringsSep " \\\n          " lib.escapeShellArg partitionPaths}
        ${verificationCommand}
      '';
      install = ''
        mkdir -p "$out/${outputDirectory}"
        cp "$build_dir/${outputDirectory}/"* "$out/${outputDirectory}/"
      '';
    };
}
