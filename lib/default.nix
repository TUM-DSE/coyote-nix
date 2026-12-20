{
  mkTools = import ./mkTools.nix;
  mkCoyoteHwStagePackage = import ./mkCoyoteHwStagePackage.nix;
  mkCoyoteSourceDelta = import ./mkCoyoteSourceDelta.nix;
  mkCoyoteBoardPackages = import ./mkCoyoteBoardPackages.nix;
  mkCoyoteShellPackage = import ./mkCoyoteShellPackage.nix;
  mkCoyoteRegionLayout = import ./mkCoyoteRegionLayout.nix;
  mkCoyoteV80StaticCheckpointPackage = import ./mkCoyoteV80StaticCheckpointPackage.nix;
  mkCoyoteAppPackage = import ./mkCoyoteAppPackage.nix;
  mkCoyoteDriverPackage = import ./mkCoyoteDriverPackage.nix;
  mkCoyoteDriverPackages = import ./mkCoyoteDriverPackages.nix;
  mkCoyoteDriverChecks = import ./mkCoyoteDriverChecks.nix;
  mkCoyoteDevShell = import ./mkCoyoteDevShell.nix;
  mkCoyoteSourceChecks = import ./mkCoyoteSourceChecks.nix;
  mkCoyoteR5FirmwarePackage = import ./mkCoyoteR5FirmwarePackage.nix;
  mkCoyoteR5BootPackage = import ./mkCoyoteR5BootPackage.nix;
  mkCoyoteV80ApuSoftware = import ./mkCoyoteV80ApuSoftware.nix;
  mkCoyoteV80ApuBootImage = import ./mkCoyoteV80ApuBootImage.nix;
  mkCoyoteV80ApuQemu = import ./mkCoyoteV80ApuQemu.nix;
  mkCoyoteV80ApuApplication = import ./mkCoyoteV80ApuApplication.nix;
  mkCoyoteShell = import ./mkCoyoteShell.nix;
  mkCoyoteApp = import ./mkCoyoteApp.nix;
  mkCoyoteExamples = import ./mkCoyoteExamples.nix;
  mkCoyoteExampleSoftware = import ./mkCoyoteExampleSoftware.nix;
  coyoteExamples = import ./coyoteExamples.nix;

  mkApp = drv: bin: {
    type = "app";
    program = "${drv}/bin/${bin}";
    meta = (drv.meta or { }) // {
      mainProgram = bin;
    };
  };
}
