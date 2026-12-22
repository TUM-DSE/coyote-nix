# Plain `coyote_driver` for the kernel amy is running.
#   nix build --impure -f driver.nix --argstr kernelDev /nix/store/<...>-linux-<ver>-dev \
#     --argstr modDirVersion <uname -r> -o roots/driver
# Get kernelDev on amy with: nix-store -q --references /run/booted-system/kernel-modules | grep -- '-dev$'
# or from the NixOS configuration; the session refuses a module whose vermagic != `uname -r`.
# The driver sources are identical in Coyote 7g1kr7 (4n8/652), 9bi6rbb and df3a6d2 (v39 shell).
{ kernelDev, modDirVersion, hostName ? "amy" }:
let
  f = builtins.getFlake "path:/home/theo/research/qshell-project/qshell/.worktrees/mixed-slot-v80";
  pkgs = f.inputs.nixpkgs.legacyPackages.x86_64-linux;
  kernel = pkgs.linuxPackages.kernel // {
    dev = builtins.storePath kernelDev;
    inherit modDirVersion;
  };
in f.inputs.coyote-nix.lib.mkCoyoteDriverPackage {
  inherit pkgs hostName;
  coyoteRoot = f.inputs.coyote;
  pname = "coyote-driver-versal-${hostName}-running";
  targetPlatform = "versal";
  driverKernel = kernel;
}
