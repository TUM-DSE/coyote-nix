# Recombine a V80 hardware build's base PDI with the A72 Linux boot chain:
# board DTB (raw, at 0x1000), TF-A BL31 (EL3, TrustZone) and U-Boot (EL2) in the
# APU subsystem, after the R5-0 image the hardware build already carries.
# Bitgen is not rerun; this is fw/apu_v80/a2/recombine_a2.sh as a derivation.
#
# hw must contain bitstreams/cyt_top_base.pdi and, unless r5Elf is null,
# the R5 firmware at r5Elf (relative to hw).
{
  pkgs,
  tools,
  hw,
  software,
  xilinxVersion,
  # FHS shell the Xilinx tool wrappers run bootgen in (site.xilinxShell).
  xilinxShell ? null,
  r5Elf ? "bitstreams/static_files/r5_provider.elf",
  pname ? "coyote-v80-apu-boot-image",
  version ? "0.1.0",
}:
let
  inherit (pkgs) lib;
  r5Image = lib.optionalString (r5Elf != null) ''
    image
    {
        id = 0x1c000000, name=rpu_subsystem, delay_handoff
        { core=r5-0, file=r5.elf }
    }
  '';
in
pkgs.stdenvNoCC.mkDerivation {
  inherit pname version;
  dontUnpack = true;
  dontFixup = true;
  nativeBuildInputs = [ tools.bootgen ];
  COYOTE_NIX_XILINX_VERSION = xilinxVersion;
  ${if xilinxShell != null then "COYOTE_NIX_XILINX_SHELL" else null} =
    if xilinxShell != null then "${xilinxShell}/bin/xilinx-shell" else null;

  buildPhase = ''
    runHook preBuild
    cp ${hw}/bitstreams/cyt_top_base.pdi base.pdi
    ${lib.optionalString (r5Elf != null) "cp ${hw}/${r5Elf} r5.elf"}
    cp ${software.boardDtb}/v80-coyote-apu.dtb board.dtb
    cp ${software.tfa}/bl31.elf bl31.elf
    cp ${software.uboot}/u-boot.elf u-boot.elf
    cat > cyt_top_apu.bif <<'EOF'
    all:
    {
        image
        {
            { type=bootimage, file=base.pdi }
        }
    ${r5Image}
        image
        {
            id = 0x1c000000, name=apu_subsystem, delay_handoff
            { type=raw, load=0x1000, file=board.dtb }
            { core=a72-0, exception_level=el-3, trustzone, file=bl31.elf }
            { core=a72-0, exception_level=el-2, file=u-boot.elf }
        }
    }
    EOF
    bootgen -arch versal -image cyt_top_apu.bif -w -o cyt_top_apu.pdi
    bootgen -arch versal -read cyt_top_apu.pdi > cyt_top_apu.read.txt
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p "$out/bitstreams" "$out/metadata"
    install -m0644 cyt_top_apu.pdi cyt_top_apu.bif "$out/bitstreams/"
    install -m0644 cyt_top_apu.read.txt "$out/metadata/"
    if [ -f ${hw}/bitstreams/cyt_top.ltx ]; then
      install -m0644 ${hw}/bitstreams/cyt_top.ltx "$out/bitstreams/cyt_top_apu.ltx"
    fi
    sha256sum "$out/bitstreams/cyt_top_apu.pdi" > "$out/metadata/sha256.txt"
    runHook postInstall
  '';
}
