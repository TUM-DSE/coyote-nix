# Plain coyote_driver (Versal) for a running kernel, from Coyote cff34479 (the A72 shell's Coyote).
#   nix build --impure -f driver.nix --argstr kernelDev /nix/store/<...>-linux-<ver>-dev \
#     --argstr modDirVersion <uname -r> --argstr hostName rose -o rose-<ver>
{ kernelDev, modDirVersion, hostName }:
let
  f = builtins.getFlake "git+file:///home/theo/.worktrees/qshell/feat-a72-slots?ref=feat/a72-slots";
  pkgs = f.inputs.nixpkgs.legacyPackages.x86_64-linux;
  coyoteRoot = builtins.fetchTree { type = "github"; owner = "TUM-DSE"; repo = "coyote"; rev = "cff34479c6691d26175aa4de39a091cb1969a1d0"; };
  kernel = pkgs.linuxPackages.kernel // { dev = builtins.storePath kernelDev; inherit modDirVersion; };
in f.inputs.coyote-nix.lib.mkCoyoteDriverPackage {
  inherit pkgs hostName coyoteRoot;
  pname = "coyote-driver-versal-${hostName}-running";
  targetPlatform = "versal";
  driverKernel = kernel;
}
