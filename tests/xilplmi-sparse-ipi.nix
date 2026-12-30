# Device-free behavioural check of the packaged xilplmi sparse-IPI repair.
# The original and packaged Versal interrupt handlers are compiled from the
# vendor source and driven through the same boundary; the original must fail
# on sparse target bits and the packaged handler must pass every case.
{
  pkgs,
  toolData,
  vendorSources,
}:
let
  vendor = vendorSources.xilplmiArchive;
  driverHeader = vendorSources.ipipsuHeader;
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
