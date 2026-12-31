{
  pkgs,
  coyoteRoot,
}:

let
  # Every check, by name. Each file below adds its checks; they may use each
  # other's through scope.
  scope = pkgs.lib.fix (
    scope:
    {
      inherit
        pkgs
        coyoteRoot
        ;
    }
    // import ./source-checks/common.nix scope
    // import ./source-checks/flow-contracts.nix scope
    // import ./source-checks/resident-control.nix scope
    // import ./source-checks/coprocessor.nix scope
    // import ./source-checks/r5.nix scope
    // import ./source-checks/data-path.nix scope
    // import ./source-checks/physical-tcl.nix scope
  );
in
{
  inherit (scope)
    appLinkIntegrityContract
    coprocessorHostApi
    coprocessorRenderContract
    coprocessorSimulation
    hlsToolSelectionContract
    hostApiCompile
    mkCoprocessorApplicationRender
    physicalTclGeneration
    r5PlatformRenderContract
    r5ProviderModel
    r5ProviderSimulation
    r5ProviderStackLint
    qdmaWriteWrapperSimulation
    qdmaReadWrapperSimulation
    peerLinkSources
    peerTransportSimulation
    residentDiscoverySimulation
    coprocessorControlSimulation
    axiTieOffSimulation
    scalarTimingGroupContracts
    renderContract
    routeValidationContract
    splitterSimulation
    ;
}
