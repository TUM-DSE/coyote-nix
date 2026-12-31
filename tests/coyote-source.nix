# Checks of the pinned Coyote sources, its driver build and verified source deltas.
q:
let
  inherit (q)
    coyote
    coyoteDeltaArguments
    coyoteDeltaBase
    coyoteDeltaCandidate
    coyoteNixLib
    defaultCoyoteSourceChecks
    invalidCoyoteDeltaRevisionEval
    pkgs
    verifiedCoyoteUserProjectDelta
    x86Check
    ;
in
{
  ${x86Check "coyote-driver-build"} = coyoteNixLib.mkCoyoteDriverPackage {
    inherit pkgs;
    coyoteRoot = coyote;
    pname = "coyote-driver-build-check";
    targetPlatform = "ultrascale_plus";
    driverKernel = pkgs.linuxPackages.kernel;
  };

  coyote-source-delta =
    let
      delta = verifiedCoyoteUserProjectDelta.coyoteSourceDelta;
      arguments = pkgs.writeText "coyote-source-delta-arguments" (
        pkgs.lib.concatLines (
          [
            "--base-source=${coyoteDeltaBase}"
            "--candidate-source=${coyoteDeltaCandidate}"
            "--base-source-id=${delta.base.sourceId}"
            "--candidate-source-id=${delta.candidate.sourceId}"
            "--base-revision=${delta.base.revision}"
            "--candidate-revision=${delta.candidate.revision}"
            "--patch-sha256=${delta.patch.sha256}"
            "--policy=${delta.policy}"
            "--policy-id=${delta.policyId}"
            "--delta-contract-id=${delta.contractId}"
          ]
          ++ map (path: "--changed-path=${path}") delta.patch.changedPaths
        )
      );
    in
    pkgs.runCommand "coyote-source-delta-check"
      {
        nativeBuildInputs = [
          pkgs.diffutils
          pkgs.git
          pkgs.jq
          pkgs.python3
        ];
      }
      ''
        bash ${./coyote-source-delta.sh} ${delta.verificationTool} \
          ${verifiedCoyoteUserProjectDelta} \
          ${coyoteDeltaCandidate} ${delta.patch.path} ${delta.contractId} ${arguments}
        touch $out
      '';

  coyote-app-link-integrity = defaultCoyoteSourceChecks.appLinkIntegrityContract;

  coyote-resident-control-render = defaultCoyoteSourceChecks.renderContract;

  coyote-coprocessor-render = defaultCoyoteSourceChecks.coprocessorRenderContract;

  coyote-route-validation-contract = defaultCoyoteSourceChecks.routeValidationContract;

  coyote-qdma-write-wrapper = defaultCoyoteSourceChecks.qdmaWriteWrapperSimulation;

  coyote-qdma-read-wrapper = defaultCoyoteSourceChecks.qdmaReadWrapperSimulation;

  coyote-resident-discovery = defaultCoyoteSourceChecks.residentDiscoverySimulation;

  coyote-coprocessor-control = defaultCoyoteSourceChecks.coprocessorControlSimulation;

  coyote-axi-tie-off = defaultCoyoteSourceChecks.axiTieOffSimulation;

  coyote-r5-provider = defaultCoyoteSourceChecks.r5ProviderSimulation;

  coyote-r5-provider-stack = defaultCoyoteSourceChecks.r5ProviderStackLint;

  coyote-r5-platform-render = defaultCoyoteSourceChecks.r5PlatformRenderContract;

  coyote-scalar-timing-group-contracts = defaultCoyoteSourceChecks.scalarTimingGroupContracts;

  coyote-resident-control-splitter = defaultCoyoteSourceChecks.splitterSimulation;

  coyote-resident-control-host-api = defaultCoyoteSourceChecks.hostApiCompile;

  coyote-u280-generated-physical-tcl = defaultCoyoteSourceChecks.physicalTclGeneration;
}
