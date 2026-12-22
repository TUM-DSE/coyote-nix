# Linux bundle for the lattice-surgery MicroBlossom A72 session: r02's Image, Linux DTB and
# initramfs (../../../a72/microblossom-hw/bundle.nix), plus a cpio appended with the
# MicroBlossom decoder, the latency tool, mb-run and the lattice-surgery syndrome sets with
# their expected results.
#   nix build --impure --expr 'import ./bundle.nix { decoder = …; rtl = …; sets = ./sets; }'
{
  # microblossom .#microblossom-a72 (static aarch64 Linux binary), store path string
  decoder,
  # microblossom .#microblossom-a72-lattice-surgery-accelerator-rtl, store path string
  rtl,
  # directory of sets: <name>/{cases.defects,expected.txt,decode.a72.log,decode.cycles,graph.json}
  sets,
}:
let
  f = builtins.getFlake "git+file:///home/theo/.worktrees/coyote-nix/feat-v80-a72";
  pkgs = f.inputs.nixpkgs.legacyPackages.x86_64-linux;
  lib = pkgs.lib;
  sp = builtins.storePath;
  lat = sp "/nix/store/xkzym4lrndzgsgq8xkyxj3liz26wyrqp-a72-mmio-lat-aarch64-unknown-linux-musl";
  kernel = sp "/nix/store/q8fa5xmsg3x507br77xfbp63ciw9di1r-coyote-v80-apu-linux-0.1.0";
  dtb = sp "/nix/store/khgspzlmz1svdbv2rp7bb23djzwgmydz-coyote-v80-apu-linux-dtb-0.1.0";
  rd = sp "/nix/store/59wq4rj36khi5f2f8pxdqsbmyd6gxylg-coyote-v80-apu-initramfs-0.1.0";
  run = ./mb-run;
  decoder' = sp decoder;
  rtl' = sp rtl;
  setsSrc = builtins.path {
    path = sets;
    name = "lattice-surgery-sets";
  };
  names = builtins.attrNames (lib.filterAttrs (_: t: t == "directory") (builtins.readDir sets));
in
pkgs.runCommand "a72-microblossom-lattice-surgery-linux-bundle" { } ''
  mkdir -p $out/share/sets
  ln -s ${kernel}/Image $out/Image
  ln -s ${dtb}/v80-coyote-apu-linux.dtb $out/v80-coyote-apu-linux.dtb
  cp ${rtl'}/accelerator-manifest.json ${rtl'}/graph.json $out/share/
  cp -r ${setsSrc}/. $out/share/sets/
  chmod -R u+w $out/share/sets
  {
    echo "dir /usr/share 0755 0 0"
    echo "dir /usr/share/microblossom 0755 0 0"
    echo "dir /usr/share/microblossom/sets 0755 0 0"
    echo "file /usr/bin/microblossom-a72 ${decoder'}/bin/microblossom-a72 0755 0 0"
    echo "file /usr/bin/a72_mmio_lat ${lat}/bin/a72_mmio_lat 0755 0 0"
    echo "file /usr/bin/mb-run ${run} 0755 0 0"
    for n in ${lib.escapeShellArgs names}; do
      echo "dir /usr/share/microblossom/sets/$n 0755 0 0"
      echo "file /usr/share/microblossom/sets/$n/cases.defects ${setsSrc}/$n/cases.defects 0644 0 0"
    done
  } > extra.list
  ${kernel}/bin/gen_init_cpio extra.list > extra.cpio
  cat ${rd}/initramfs.cpio extra.cpio > $out/initramfs.cpio
  cp extra.list $out/share/initramfs-extra.list
  cp extra.cpio $out/share/initramfs-extra.cpio
  (cd $out && find share -type f ! -name sha256.txt | sort | xargs sha256sum > share/sha256.txt)
''
