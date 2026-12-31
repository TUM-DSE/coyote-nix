# Vivado 2025.1 tool-data root for the xilplmi_v2_2 sparse-IPI dispatch repair.
#
# The root is a complete copy of the vendor xilplmi_v2_2 component, taken from
# the site's Vivado 2025.1 installation as a hash-pinned archive (see
# xilplmiVendorSources.nix), with one reviewed patch applied to the Versal
# server interrupt dispatch. It is consumed as a declared tool-data overlay
# (see mkTools' toolDataOverlay), so the vendor installation is not modified.
{ pkgs, vendorSources }:
let
  vendor = vendorSources.xilplmiArchive;
  patch = ../nix/tool-data/xilplmi-2025.1-sparse-ipi.patch;
  component = "data/embeddedsw/lib/sw_services/xilplmi_v2_2";
  # xplmi_plat.c of the vendor component, before the patch
  originalSourceSha256 = "43855ed1ea41a712dc82857829657874408daa365bd641c03cb05010a63c0587";
in
pkgs.runCommand "xilplmi-sparse-ipi-tool-data-2025.1"
  {
    nativeBuildInputs = [
      pkgs.gnutar
      pkgs.patch
    ];
    passthru.xilinxVersion = "2025.1";
  }
  ''
    mkdir -p "$out/data/embeddedsw/lib/sw_services" "$out/metadata"
    tar -xf ${vendor} -C "$out/data/embeddedsw/lib/sw_services"
    chmod -R u+w "$out/data/embeddedsw"
    cd "$out/data/embeddedsw"
    source=lib/sw_services/xilplmi_v2_2/src/versal/server/xplmi_plat.c
    echo "${originalSourceSha256}  $source" | sha256sum -c -
    sha256sum "$source" > "$out/metadata/original-source.sha256"
    patch --fuzz=0 -p1 < ${patch}
    sha256sum "$source" > "$out/metadata/patched-source.sha256"
    sha256sum ${vendor} ${patch} > "$out/metadata/inputs.sha256"
    printf '%s\n' '2025.1' > "$out/metadata/xilinx-version"
    test -f "$out/${component}/src/versal/server/xplmi_plat.c"
  ''
