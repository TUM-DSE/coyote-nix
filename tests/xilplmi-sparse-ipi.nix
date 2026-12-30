# Device-free behavioural check of the packaged xilplmi sparse-IPI repair.
# The original and packaged Versal interrupt handlers are compiled from the
# vendor source and driven through the same boundary; the original must fail
# on sparse target bits and the packaged handler must pass every case.
{
  pkgs,
  toolData,
}:
let
  vendor = pkgs.requireFile {
    name = "xilplmi-vendor-2025.1.tar";
    sha256 = "8c21c491449ce4f18d28c92611057f33a586b838c7d0a8607519fda1f4d163ea";
    message = "Import the Vivado 2025.1 xilplmi_v2_2 archive; see lib/xilplmiSparseIpiToolData.nix.";
  };
  # The IPI driver version selected by the 2025.1 native build (ipipsu_v2_17).
  driverHeader = pkgs.requireFile {
    name = "xipipsu.h";
    sha256 = "f163a3ddd5573b7c02666285779f430d8fd3aabb29d97839eb6165bd0aed13f5";
    message = "Import the Vivado 2025.1 ipipsu_v2_17 src/xipipsu.h with nix-store --add-fixed sha256.";
  };
in
pkgs.runCommand "xilplmi-sparse-ipi-regression"
  {
    nativeBuildInputs = [
      pkgs.gnutar
      pkgs.python3
      pkgs.stdenv.cc
    ];
  }
  ''
    tar -xf ${vendor}
    python3 ${./xilplmi-sparse-ipi/regression.py} \
      xilplmi_v2_2/src/versal/server/xplmi_plat.c \
      ${toolData}/data/embeddedsw/lib/sw_services/xilplmi_v2_2/src/versal/server/xplmi_plat.c \
      ${driverHeader} \
      xilplmi_v2_2/src/common/server/xplmi_ipi.h \
      ${./xilplmi-sparse-ipi/regression.c} \
      "$out"
    test -s "$out/patched.log"
  ''
