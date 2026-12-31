# Build a vFPGA application on the V80 with the A72 enabled, in one piece with
# the static layer and shell of example 14 (R5 co-processor provider, A72,
# 333 MHz static clock), and recombine its PDI with the A72 Linux boot chain.
#
# The A72 static cannot be shared with separately built applications: its R5
# platform changes the CIPS, which Coyote builds only with BUILD_STATIC=1 and
# without vFPGA reconfiguration. The application therefore replaces example
# 14's vFPGA body (hw/src) in the same build, and its full image carries it.
#
# vfpgaSource is copied over example 14's hw/src: it provides vfpga_top.svh and
# may add hdl/ files and init_ip.tcl. Example 14's hdl/ (co-processor slave,
# host-stream loopback) stays available to it.
#
# cmakeSettings sets further Coyote CMake variables of the build, e.g.
# { EN_APU_DIRECT_CTRL = 1; } for the direct A72 control window, or an
# IMPLEMENTATION_*_DIRECTIVE. Each becomes `set(NAME VALUE)` in the example's
# CMakeLists.txt after the A72 settings; names are CMake identifiers and values
# single tokens. Without settings the build is the same as before.
#
# Returns { hw, bootImage, software, hwSource }: the hardware build, its PDI
# recombined with TF-A, U-Boot and the board DTB, mkCoyoteV80ApuSoftware and
# the hardware project the build used.
{
  pkgs,
  # From coyote-nix's mkTools for coyoteRoot and the site's Xilinx root.
  tools,
  # Tools for the boot-image Bootgen step; the site's Xilinx shell must be
  # among their runtime inputs where the site has one.
  bootImageTools ? tools,
  coyoteRoot,
  # The site's Xilinx facts (doctor-cluster-xilinx's mkXilinxContext shape)
  # with a v80 board.
  site,
  # Application name, in Coyote's example naming (letters, digits, _).
  name,
  vfpgaSource,
  software ? import ./mkCoyoteV80ApuSoftware.nix { inherit pkgs coyoteRoot; },
  strict ? false,
  version ? "0.1.0",
  cmakeSettings ? { },
}:
let
  inherit (pkgs) lib;
  settingValue =
    value: if builtins.isBool value then (if value then "1" else "0") else toString value;
  settingLine = name: value: "set(${name} ${settingValue value})";
  settingLines = lib.mapAttrsToList settingLine cmakeSettings;
  validSettings = lib.all (
    name:
    builtins.match "[A-Z][A-Z0-9_]*" name != null
    && builtins.match "[A-Za-z0-9_.:+-]+" (settingValue cmakeSettings.${name}) != null
  ) (lib.attrNames cmakeSettings);
  settingsPatch = lib.concatMapStrings (line: ''
    sed -i 's|^set(STATIC_LOCK 0)$|&\n${line}|' CMakeLists.txt
    grep -qxF '${line}' CMakeLists.txt
  '') (lib.reverseList settingLines);
  base = (import ./coyoteExamples.nix).apu_linux;
  examples = import ./mkCoyoteExamples.nix {
    inherit
      pkgs
      tools
      coyoteRoot
      site
      strict
      version
      ;
    examples = [ name ];
    extraExamples.${name} = base // {
      hwOverlay = vfpgaSource;
      # The image is built from the routed design; the application does not
      # publish a reusable static, so it skips the locked static checkpoint.
      hwPatch.v80 =
        base.hwPatch.v80
        + ''
          sed -i 's|^set(EN_APU 1)$|&\nset(STATIC_LOCK 0)|' CMakeLists.txt
          grep -qx 'set(STATIC_LOCK 0)' CMakeLists.txt
        ''
        + settingsPatch;
    };
  };
  inherit (examples.v80.${name}) hw hwSource;
  bootImage = import ./mkCoyoteV80ApuBootImage.nix {
    inherit pkgs software hw;
    tools = bootImageTools;
    xilinxShell = site.xilinxShell or null;
    inherit (site.boards.v80) xilinxVersion;
    pname = "coyote-v80-apu-${lib.replaceStrings [ "_" ] [ "-" ] name}-boot-image";
  };
in
if !(builtins.match "[A-Za-z0-9_]+" name != null) then
  throw "coyote-nix: mkCoyoteV80ApuApplication: name must use letters, digits and _"
else if !validSettings then
  throw (
    lib.concatStrings [
      "coyote-nix: mkCoyoteV80ApuApplication: cmakeSettings need CMake variable names"
      " and single-token values"
    ]
  )
else
  {
    inherit
      hw
      hwSource
      bootImage
      software
      ;
  }
