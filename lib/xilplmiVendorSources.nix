# Unmodified Vivado 2025.1 vendor sources used by the xilplmi sparse-IPI repair,
# taken from the site's Xilinx installation inside the build.
#
# The installation lives outside the store under xilinxShareRoot, so the build
# sandbox must see it (extra-sandbox-paths), like every hardware build. Both
# outputs are fixed-output derivations: their content hashes are the integrity
# check, and a different installation fails the build instead of changing the
# result. The archive is a deterministic GNU tar of the component:
#   tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
#     -C <Vivado 2025.1 data>/embeddedsw/lib/sw_services -cf xilplmi-vendor-2025.1.tar xilplmi_v2_2
{
  pkgs,
  xilinxShareRoot,
}:
let
  version = "2025.1";
  root = toString xilinxShareRoot;

  fromInstallation =
    {
      name,
      sha256,
      description,
      produce,
    }:
    pkgs.runCommand name
      {
        nativeBuildInputs = [ pkgs.gnutar ];
        outputHashMode = "flat";
        outputHashAlgo = "sha256";
        outputHash = sha256;
      }
      ''
        data=
        for candidate in "${root}/${version}/Vivado/data" "${root}/Vivado/${version}/data"; do
          if [ -d "$candidate/embeddedsw" ]; then
            data="$candidate"
            break
          fi
        done
        if [ -z "$data" ]; then
          echo "ERROR: the Vivado ${version} installation under ${root}" \
            "is not visible in the build sandbox." >&2
          echo "Looked for ${root}/${version}/Vivado/data and ${root}/Vivado/${version}/data." >&2
          echo "Add ${root} to extra-sandbox-paths in the Nix configuration, or set" \
            "nixConfig.extra-sandbox-paths in the consuming flake." >&2
          exit 1
        fi
        ${produce}
        if ! echo "${sha256}  $out" | sha256sum -c --status -; then
          echo "ERROR: ${description} from $data" \
            "does not match the reviewed Vivado ${version} copy." >&2
          echo "expected sha256 ${sha256}, got $(sha256sum "$out" | cut -d' ' -f1)" >&2
          exit 1
        fi
      '';
in
{
  # The xilplmi_v2_2 component; the archive's top-level directory is xilplmi_v2_2.
  xilplmiArchive = fromInstallation {
    name = "xilplmi-vendor-2025.1.tar";
    sha256 = "8c21c491449ce4f18d28c92611057f33a586b838c7d0a8607519fda1f4d163ea";
    description = "embeddedsw/lib/sw_services/xilplmi_v2_2";
    produce = ''
      tar --sort=name --mtime=@0 --owner=0 --group=0 --numeric-owner \
        -C "$data/embeddedsw/lib/sw_services" -cf "$out" xilplmi_v2_2
    '';
  };

  # The IPI driver header of the version the 2025.1 native build selects (ipipsu_v2_17).
  ipipsuHeader = fromInstallation {
    name = "xipipsu.h";
    sha256 = "f163a3ddd5573b7c02666285779f430d8fd3aabb29d97839eb6165bd0aed13f5";
    description = "embeddedsw/XilinxProcessorIPLib/drivers/ipipsu_v2_17/src/xipipsu.h";
    produce = ''
      cat "$data/embeddedsw/XilinxProcessorIPLib/drivers/ipipsu_v2_17/src/xipipsu.h" > "$out"
    '';
  };
}
