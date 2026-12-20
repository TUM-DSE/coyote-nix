# Run the V80 A72 software on QEMU's Versal virt machine (no board needed).
#
#   runner          coyote-v80-apu-qemu (nix/tools/v80-apu-qemu.py) with the images
#   firstLightTest  apu.elf from OCM: handshake magic, heartbeat, UART0 output
#   bootTest        U-Boot prompt, then the host boot tool against DDR backed by a
#                   file: push + CRC-check Linux, booti, shell, shared-DDR exchange,
#                   vFPGA register read from a mock page, and the a72_vfpga mailbox
#
# QEMU models the PS but not the PMC/PLM, the IPI block, the NoC or the PL. TF-A
# needs the PLM, so it is not run: U-Boot starts at EL3 and Linux gets a device
# tree without PSCI (one CPU). Everything else is the image the board boots.
{
  pkgs,
  software,
  qemu ? pkgs.qemu,
  # Page of DDR (outside Linux RAM) that stands in for vFPGA 0's registers.
  vfpgaMock ? "0x70000000",
  mailboxExchanges ? 16,
  version ? "0.1.0",
}:
let
  inherit (pkgs) lib;

  runner = pkgs.writeShellApplication {
    name = "coyote-v80-apu-qemu";
    runtimeInputs = [
      qemu
      pkgs.python3
      pkgs.coreutils
    ];
    text = ''
      exec python3 ${../nix/tools/v80-apu-qemu.py} "$@"
    '';
  };

  # The Linux device tree without PSCI and the second CPU: there is no TF-A.
  linuxDtbEmulation =
    pkgs.runCommand "coyote-v80-apu-linux-dtb-emulation-${version}"
      { nativeBuildInputs = [ pkgs.dtc ]; }
      ''
        mkdir -p "$out" work/a2 work/a3
        cp ${software.apuSource}/a2/v80-coyote-apu.dts work/a2/
        cp ${software.apuSource}/a3/v80-coyote-apu-linux.dts work/a3/
        cat > work/a3/emulation.dts <<'EOF'
        /include/ "v80-coyote-apu-linux.dts"
        / {
        	/delete-node/ psci;
        	cpus {
        		/delete-node/ cpu@1;
        		cpu@0 {
        			/delete-property/ enable-method;
        		};
        	};
        };
        EOF
        dtc -I dts -O dtb -o "$out/v80-coyote-apu-linux.dtb" work/a3/emulation.dts
      '';

  linuxEmulation = pkgs.runCommand "coyote-v80-apu-linux-bundle-emulation-${version}" { } ''
    mkdir -p "$out"
    ln -s ${software.kernel}/Image "$out/Image"
    ln -s ${linuxDtbEmulation}/v80-coyote-apu-linux.dtb "$out/v80-coyote-apu-linux.dtb"
    ln -s ${software.initramfs}/initramfs.cpio "$out/initramfs.cpio"
  '';

  firstLightTest =
    pkgs.runCommand "coyote-v80-apu-qemu-first-light-${version}" { nativeBuildInputs = [ runner ]; }
      ''
        mkdir -p "$out"
        coyote-v80-apu-qemu first-light --out "$out" --seconds 5 \
          --first-light ${software.firstLight}/apu.elf 2>&1 | tee "$out/result.txt"
        grep -q '^\[first-light\] PASS' "$out/result.txt"
      '';

  bootTest =
    pkgs.runCommand "coyote-v80-apu-qemu-boot-${version}" { nativeBuildInputs = [ runner ]; }
      ''
        mkdir -p "$out"
        coyote-v80-apu-qemu boot --out "$out" --seconds 120 --timeout 1500 \
          --uboot ${software.uboot}/u-boot.elf \
          --board-dtb ${software.boardDtb}/v80-coyote-apu.dtb \
          --boot-tool ${lib.getExe software.bootTool} \
          --vfpga-mock ${vfpgaMock} \
          -- --build ${linuxEmulation} --selftest --mailbox ${toString mailboxExchanges} \
          2>&1 | tee "$out/result.txt"
        grep -q '^\[boot\] PASS' "$out/result.txt"
      '';
in
{
  inherit
    runner
    linuxDtbEmulation
    linuxEmulation
    firstLightTest
    bootTest
    ;
}
