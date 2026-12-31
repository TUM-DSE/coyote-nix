# Software for the V80's Cortex-A72 (APU), built from Coyote's fw/apu_v80:
#
#   firstLight  bare-metal OCM image the PDI starts on the A72 (apu.elf)
#   tfa         TF-A BL31 for PLAT=versal, PL011 console
#   uboot       U-Boot (xilinx_versal_virt_defconfig + uboot.fragment)
#   boardDtb    board device tree the PDI places at 0x1000 for U-Boot
#   kernel      linux-xlnx Image (xilinx_defconfig + linux.fragment, a3/linux-patches/*.patch)
#   linuxDtb    Linux device tree (RAM 0x0200_0000-0x4000_0000)
#   a72Vfpga    static on-target /dev/mem utility (vFPGA registers, host mailbox)
#   initramfs   busybox + a72_vfpga
#   linux       Image, Linux DTB and initramfs in the layout boot_a3.py reads
#   bootTool    coyote-v80-apu-boot: pushes Linux over PCIe and boots it from U-Boot
#
# Everything uses nixpkgs' AArch64 cross toolchain; no Vitis toolchain is needed.
# The Xilinx forks are pinned to the release whose PLM/XilPM API TF-A talks to.
{
  pkgs,
  coyoteRoot,
  xilinxRelease ? "xilinx-v2025.1",
  tfaHash ? "sha256-HIqfsenTlAU+e3SmKfHZNLrPDcUZIWF222Ur0BYS7zc=",
  ubootHash ? "sha256-RTcd7MR37E4yVGWP3RMruyKBI4tz8ex7mY1f5F2xd00=",
  linuxHash ? "sha256-XrlzAl7/XjJsKPzQwp+ufwTmD1OrzgBE+8RDtByubUg=",
  version ? "0.1.0",
}:
let
  inherit (pkgs) lib;
  cross = pkgs.pkgsCross.aarch64-multiplatform;
  crossStatic = pkgs.pkgsCross.aarch64-multiplatform-musl.pkgsStatic;
  # Bare-metal toolchain, like Vitis' aarch64-none-elf: no PIE, no separate-code.
  crossBare = pkgs.pkgsCross.aarch64-embedded;
  bareReadelf = "${crossBare.stdenv.cc.targetPrefix}readelf";
  # the kernel configuration check's failure for one fragment line
  notHonoured = ''{ echo "fragment not honoured: $line"; exit 1; }'';
  prefix = cross.stdenv.cc.targetPrefix;
  apuSrc = "${coyoteRoot}/fw/apu_v80";
  # Coyote's kernel patches (e.g. drivers its Linux device tree binds), in name order.
  # Trees without the directory build the kernel exactly as before.
  linuxPatchDir = "${apuSrc}/a3/linux-patches";
  linuxPatches = lib.optionals (builtins.pathExists linuxPatchDir) (
    map (name: "${linuxPatchDir}/${name}") (
      lib.sort lib.lessThan (
        builtins.attrNames (
          lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".patch" name) (
            builtins.readDir linuxPatchDir
          )
        )
      )
    )
  );

  fetchXilinx =
    repo: hash:
    pkgs.fetchFromGitHub {
      owner = "Xilinx";
      inherit repo hash;
      rev = xilinxRelease;
    };

  crossBuild =
    args:
    pkgs.stdenv.mkDerivation (
      {
        inherit version;
        nativeBuildInputs = [ cross.stdenv.cc ] ++ (args.nativeBuildInputs or [ ]);
        hardeningDisable = [ "all" ];
        dontStrip = true;
        dontPatchELF = true;
        enableParallelBuilding = true;
      }
      // removeAttrs args [ "nativeBuildInputs" ]
    );

  firstLight = crossBuild {
    pname = "coyote-v80-apu-first-light";
    src = apuSrc;
    nativeBuildInputs = [ crossBare.stdenv.cc ];
    buildPhase = ''
      runHook preBuild
      CC=${crossBare.stdenv.cc.targetPrefix}gcc bash ./build.sh "$PWD/apu_first_light.elf"
      runHook postBuild
    '';
    # The image must start at 0xFFFC1000; a 64 KB max-page-size back-aligns it
    # onto OCM the A72 does not own (see fw/apu_v80/README.md).
    doCheck = true;
    checkPhase = ''
      ${bareReadelf} -lW apu_first_light.elf | awk '$1 == "LOAD" { print $3 }' > load-addresses
      if [ "$(head -n1 load-addresses)" != "0x00000000fffc1000" ]; then
        echo "first LOAD segment is at $(head -n1 load-addresses), not 0xfffc1000" >&2
        exit 1
      fi
    '';
    installPhase = ''
      install -Dm0644 apu_first_light.elf "$out/apu.elf"
    '';
  };

  tfa = crossBuild {
    pname = "coyote-v80-apu-tfa";
    src = fetchXilinx "arm-trusted-firmware" tfaHash;
    # TF-A takes CC from the environment, where stdenv sets the host compiler.
    makeFlags = [
      "CROSS_COMPILE=${prefix}"
      "CC=${prefix}gcc"
      "LD=${prefix}gcc"
      "AS=${prefix}gcc"
      "CPP=${prefix}cpp"
      "OC=${prefix}objcopy"
      "OD=${prefix}objdump"
      "AR=${prefix}ar"
      "PLAT=versal"
      "RESET_TO_BL31=1"
      "VERSAL_CONSOLE=pl011"
      "bl31"
    ];
    installPhase = ''
      install -Dm0644 build/versal/release/bl31/bl31.elf "$out/bl31.elf"
    '';
  };

  uboot = crossBuild {
    pname = "coyote-v80-apu-u-boot";
    src = fetchXilinx "u-boot-xlnx" ubootHash;
    nativeBuildInputs = with pkgs; [
      bison
      flex
      bc
      dtc
      python3
      python3Packages.setuptools
      python3Packages.pyelftools
      swig
      openssl
      gnutls
      ncurses
    ];
    depsBuildBuild = [ pkgs.stdenv.cc ];
    postPatch = ''
      patchShebangs tools scripts arch/arm/mach-versal 2>/dev/null || true
    '';
    configurePhase = ''
      runHook preConfigure
      make CROSS_COMPILE=${prefix} xilinx_versal_virt_defconfig
      cat ${apuSrc}/a2/uboot.fragment >> .config
      make CROSS_COMPILE=${prefix} olddefconfig
      runHook postConfigure
    '';
    makeFlags = [ "CROSS_COMPILE=${prefix}" ];
    installPhase = ''
      install -Dm0644 u-boot "$out/u-boot.elf"
      install -Dm0644 .config "$out/u-boot.config"
    '';
  };

  boardDtb =
    pkgs.runCommand "coyote-v80-apu-board-dtb-${version}" { nativeBuildInputs = [ pkgs.dtc ]; }
      ''
        mkdir -p "$out"
        dtc -I dts -O dtb -o "$out/v80-coyote-apu.dtb" ${apuSrc}/a2/v80-coyote-apu.dts
      '';

  linuxDtb =
    pkgs.runCommand "coyote-v80-apu-linux-dtb-${version}" { nativeBuildInputs = [ pkgs.dtc ]; }
      ''
        mkdir -p "$out" work/a2 work/a3
        cp ${apuSrc}/a2/v80-coyote-apu.dts work/a2/
        cp ${apuSrc}/a3/v80-coyote-apu-linux.dts work/a3/
        dtc -I dts -O dtb -o "$out/v80-coyote-apu-linux.dtb" work/a3/v80-coyote-apu-linux.dts
      '';

  kernel = crossBuild (
    {
      pname = "coyote-v80-apu-linux";
      src = fetchXilinx "linux-xlnx" linuxHash;
      nativeBuildInputs = with pkgs; [
        bison
        flex
        bc
        perl
        python3
        openssl
        elfutils
        kmod
        cpio
      ];
      depsBuildBuild = [ pkgs.stdenv.cc ];
      postPatch = ''
        patchShebangs scripts
      '';
      configurePhase = ''
        runHook preConfigure
        kmake() { make ARCH=arm64 CROSS_COMPILE=${prefix} O=build "$@"; }
        kmake xilinx_defconfig
        scripts/kconfig/merge_config.sh -m -O build build/.config ${apuSrc}/a3/linux.fragment
        kmake olddefconfig
        # Fail if a fragment line was overridden by a select/depends.
        while read -r line; do
          case "$line" in
            CONFIG_*=*) grep -qx "$line" build/.config || ${notHonoured} ;;
            "# CONFIG_"*" is not set") sym=''${line#\# }; sym=''${sym%% *}
              ! grep -q "^$sym=" build/.config || ${notHonoured} ;;
          esac
        done < ${apuSrc}/a3/linux.fragment
        runHook postConfigure
      '';
      buildPhase = ''
        runHook preBuild
        make ARCH=arm64 CROSS_COMPILE=${prefix} O=build -j$NIX_BUILD_CORES Image
        runHook postBuild
      '';
      installPhase = ''
        install -Dm0644 build/arch/arm64/boot/Image "$out/Image"
        install -Dm0644 build/.config "$out/linux.config"
        install -Dm0755 build/usr/gen_init_cpio "$out/bin/gen_init_cpio"
      '';
    }
    // lib.optionalAttrs (linuxPatches != [ ]) { patches = linuxPatches; }
  );

  a72Vfpga = crossStatic.stdenv.mkDerivation {
    pname = "coyote-v80-a72-vfpga";
    inherit version;
    src = "${apuSrc}/a3/rootfs";
    dontConfigure = true;
    buildPhase = ''
      $CC -static -O2 -Wall -Wextra -Werror -o a72_vfpga a72_vfpga.c
    '';
    installPhase = ''
      install -Dm0755 a72_vfpga "$out/bin/a72_vfpga"
    '';
  };

  busybox = crossStatic.busybox;

  initramfs =
    pkgs.runCommand "coyote-v80-apu-initramfs-${version}"
      {
        passthru = { inherit busybox a72Vfpga; };
      }
      ''
        mkdir -p "$out"
        cat > initramfs.list <<EOF
        dir /dev 0755 0 0
        nod /dev/console 0600 0 0 c 5 1
        dir /proc 0755 0 0
        dir /sys 0755 0 0
        dir /tmp 1777 0 0
        dir /root 0700 0 0
        dir /etc 0755 0 0
        dir /bin 0755 0 0
        dir /sbin 0755 0 0
        dir /usr 0755 0 0
        dir /usr/bin 0755 0 0
        dir /usr/sbin 0755 0 0
        file /bin/busybox ${busybox}/bin/busybox 0755 0 0
        slink /bin/sh busybox 0777 0 0
        file /init ${apuSrc}/a3/rootfs/init 0755 0 0
        file /etc/profile ${apuSrc}/a3/rootfs/profile 0644 0 0
        file /usr/bin/a72_vfpga ${a72Vfpga}/bin/a72_vfpga 0755 0 0
        EOF
        ${kernel}/bin/gen_init_cpio initramfs.list > "$out/initramfs.cpio"
        cp initramfs.list "$out/"
      '';

  # The file names and layout boot_a3.py expects in its --build directory.
  linux = pkgs.runCommand "coyote-v80-apu-linux-bundle-${version}" { } ''
    mkdir -p "$out"
    ln -s ${kernel}/Image "$out/Image"
    ln -s ${linuxDtb}/v80-coyote-apu-linux.dtb "$out/v80-coyote-apu-linux.dtb"
    ln -s ${initramfs}/initramfs.cpio "$out/initramfs.cpio"
  '';

  bootTool =
    pkgs.runCommand "coyote-v80-apu-boot-${version}"
      {
        nativeBuildInputs = [ pkgs.makeWrapper ];
        meta.mainProgram = "coyote-v80-apu-boot";
      }
      ''
        install -Dm0755 ${apuSrc}/a3/boot_a3.py "$out/libexec/boot_a3.py"
        makeWrapper ${pkgs.python3}/bin/python3 "$out/bin/coyote-v80-apu-boot" \
          --add-flags "$out/libexec/boot_a3.py" \
          --add-flags "--build ${linux}" \
          --prefix PATH : ${lib.makeBinPath [ pkgs.coreutils ]}
      '';
in
{
  apuSource = apuSrc;
  inherit
    firstLight
    tfa
    uboot
    boardDtb
    kernel
    linuxDtb
    a72Vfpga
    busybox
    initramfs
    linux
    bootTool
    ;
}
