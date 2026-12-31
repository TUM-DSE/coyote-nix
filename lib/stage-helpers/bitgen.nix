# The final stage: bitstream generation, its reports and the artifact
# manifest.
scope:
let
  inherit (scope)
    installCheckpointReports
    lib
    pkgs
    ;
in
rec {
  # The bitgen script's long lines, as Nix strings so the script stays the
  # same text.
  bitgenMarkerObserved = ''"$([ -f "$completion_marker" ] && echo true || echo false)"'';
  bitgenAnomaly = lib.concatStrings [
    "(if $exitCode != 0 and $completionMarkerObserved"
    " then \"post-completion-nonzero-exit\" else null end)"
  ];
  bitgenMissingArtifact =
    artifact:
    lib.concatStrings [
      "ERROR: Vivado bitgen failed and expected artifact is missing:"
      " $build_dir/bitstreams/${artifact}"
    ];
  bitgenNonzeroExit = lib.concatStrings [
    "WARNING: Vivado bitgen exited with status $vivado_status after writing its completion"
    " marker and all expected final artifacts; continuing."
  ];
  bitgenNonzeroExitHint = lib.concatStrings [
    "WARNING: This indicates a failure after the Tcl flow completed;"
    " inspect $build_dir/vivado.log."
  ];

  installFinalReportsAndArtifacts = artifacts: ''
    ${installCheckpointReports {
      copyAllCheckpoints = true;
      copyAllReports = true;
    }}
    mkdir -p "$out/bitstreams"
    ${lib.concatMapStringsSep "\n" (artifact: ''
      install -D -m0644 "$build_dir/bitstreams/${artifact}" "$out/bitstreams/${artifact}"
    '') artifacts}
  '';

  finalBitgenCommand = artifacts: ''
    rm -f "$build_dir/bitstreams/complete"
    set +e
    vivado -mode tcl -source "$build_dir/bitgen.tcl" -notrace
    vivado_status=$?
    set -e

    completion_marker="$build_dir/bitstreams/complete"
    mkdir -p "$build_dir/metadata"
    ${pkgs.jq}/bin/jq -n \
      --arg tool vivado \
      --argjson exitCode "$vivado_status" \
      --argjson completionMarkerObserved ${bitgenMarkerObserved} \
      '{
        schemaVersion: 1,
        kind: "coyote-primary-tool-invocation",
        tool: $tool,
        exitCode: $exitCode,
        completionMarkerObserved: $completionMarkerObserved,
        anomaly: ${bitgenAnomaly}
      }' > "$build_dir/metadata/primary-tool.json"
    if [ ! -f "$completion_marker" ]; then
      echo "ERROR: Vivado bitgen did not produce its completion marker: $completion_marker" >&2
      if [ "$vivado_status" -ne 0 ]; then
        exit "$vivado_status"
      fi
      exit 1
    fi

    if [ "$vivado_status" -ne 0 ]; then
      missing_artifacts=0
      ${lib.concatMapStringsSep "\n" (artifact: ''
        if [ ! -e "$build_dir/bitstreams/${artifact}" ]; then
          echo "${bitgenMissingArtifact artifact}" >&2
          missing_artifacts=1
        fi
      '') artifacts}

      if [ "$missing_artifacts" -ne 0 ]; then
        exit "$vivado_status"
      fi

      echo "${bitgenNonzeroExit}" >&2
      echo "${bitgenNonzeroExitHint}" >&2
    fi
  '';

  writeArtifactManifest =
    {
      roots,
      output,
    }:
    ''
      manifest_entries="$TMPDIR/coyote-artifacts.jsonl"
      : > "$manifest_entries"
      ${lib.concatMapStringsSep "\n" (root: ''
        if [ -e "${root}" ]; then
          while IFS= read -r -d $'\0' artifact; do
            relative_path="''${artifact#"$out/"}"
            artifact_sha256="$(sha256sum "$artifact" | cut -d ' ' -f 1)"
            jq -cn \
              --arg path "$relative_path" \
              --arg sha256 "$artifact_sha256" \
              '{ path: $path, sha256: $sha256 }' >> "$manifest_entries"
          done < <(find "${root}" -type f -print0 | sort -z)
        fi
      '') roots}
      jq -s '.' "$manifest_entries" > "${output}"
    '';
}
