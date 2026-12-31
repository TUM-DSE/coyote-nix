# The validation result a stage records: accepted or rejected, with reasons.
scope:
let
  inherit (scope)
    lib
    pkgs
    ;
in
rec {
  # The validation result's policy fields (one jq line in the script).
  validationPolicy = lib.concatStrings [
    ". + { strict: $strict, timingEnforced: $timingEnforced,"
    " timingPolicy: (if $timingEnforced then \"enforce\" else \"warn\" end) }"
  ];

  # Coyote's validate phase writes validation.json with outcome "accepted" or
  # "rejected" and its reasons (incomplete routing, bitstream DRC, timing).
  # This derivation reports it. Only a strict build fails on "rejected";
  # otherwise the result travels with the bitstream as metadata.
  mkValidationResult =
    {
      pname,
      stage,
      validationPath,
      strict ? false,
      timingEnforced ? true,
    }:
    assert builtins.isBool strict;
    assert builtins.isBool timingEnforced;
    pkgs.runCommand pname { nativeBuildInputs = [ pkgs.jq ]; } ''
      validation=${stage}/${validationPath}
      outcome="$(jq -r '.outcome' "$validation")"
      case "$outcome" in
        accepted) ;;
        rejected)
          echo "${
            if strict then "ERROR" else "WARNING"
          }: implementation validation rejected ${stage}:" >&2
          jq -r '.reasons[] | "  - " + .' "$validation" >&2
          ${lib.optionalString strict "exit 1"}
          ;;
        *)
          echo "ERROR: unknown validation outcome '$outcome' in $validation" >&2
          exit 1
          ;;
      esac
      mkdir -p "$out/metadata"
      for directory in checkpoints reports logs; do
        if [ -e ${stage}/"$directory" ]; then
          ln -s ${stage}/"$directory" "$out/$directory"
        fi
      done
      jq \
        --argjson strict ${lib.boolToString strict} \
        --argjson timingEnforced ${lib.boolToString timingEnforced} \
        '${validationPolicy}' \
        "$validation" > "$out/metadata/validation.json"
      printf '%s\n' "$outcome" > "$out/metadata/outcome"
    '';

  # Shell code for a final stage: copy the validation result next to the
  # bitstreams and repeat a rejection, so it is visible in every build log.
  installValidationResult = validationResult: ''
    mkdir -p "$out/metadata"
    install -m0644 ${validationResult}/metadata/validation.json "$out/metadata/validation.json"
    if [ "$(jq -r '.outcome' "$out/metadata/validation.json")" != accepted ]; then
      echo "WARNING: these bitstreams come from a design that failed validation:" >&2
      jq -r '.reasons[] | "  - " + .' "$out/metadata/validation.json" >&2
    fi
  '';
}
