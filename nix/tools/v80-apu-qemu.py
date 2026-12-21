#!/usr/bin/env python3
"""Run the V80 A72 boot chain on QEMU's Versal virt machine.

QEMU models the Versal PS (A72s, GIC, PL011 UARTs, OCM, DDR) but not the PMC/PLM, the
NoC or the PL. This runner stands in for what the PDI and the host do on the card:

  first-light  load apu.elf into OCM and start it on A72-0, as the PLM does; then read
               the handshake block (0xFFFD_0000) through the QEMU monitor.
  boot         load the board DTB at 0x1000 and U-Boot, as the PLM does for the APU
               subsystem, with DDR backed by a shared file. With --boot-tool, run the host
               boot tool against that file (standing in for the PCIe BAR4 window onto
               DDR 0x0) and the emulated UART0, then stop QEMU.

TF-A cannot run here: it asks the PLM for the chip ID and handoff parameters over IPI,
and QEMU models neither the PMC nor the IPI block. Without --tfa, U-Boot starts at EL3
instead of EL2 and there is no PSCI firmware, so Linux must be given a device tree
without PSCI (one CPU); see mkCoyoteV80ApuQemu.nix.

The vFPGA is not modelled. --vfpga-mock ADDR seeds a page of DDR outside Linux RAM with
the example 14 register values, so the tool's register check has a target.
"""
import argparse, os, shutil, signal, socket, struct, subprocess, sys, tempfile, time

DDR_SIZE = 2 << 30
R5VP_MAGIC = 0x52355650
HANDSHAKE = 0xFFFD0000
APU_MAGIC = 0xA72F1157


def wait_for(path, timeout):
    end = time.time() + timeout
    while time.time() < end:
        if os.path.exists(path):
            return True
        time.sleep(0.05)
    return False


class Monitor:
    def __init__(self, path):
        self.s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.s.connect(path)
        self.read_until(b"(qemu) ")

    def read_until(self, token, timeout=10):
        buf, end = b"", time.time() + timeout
        self.s.settimeout(0.5)
        while time.time() < end:
            try:
                chunk = self.s.recv(4096)
            except socket.timeout:
                continue
            if not chunk:
                break
            buf += chunk
            if token in buf:
                return buf.decode(errors="replace")
        raise TimeoutError(f"monitor: no {token!r}")

    def cmd(self, line):
        self.s.sendall(line.encode() + b"\n")
        return self.read_until(b"(qemu) ")

    def words(self, addr, n):
        out = self.cmd(f"xp /{n}wx {addr:#x}")
        vals = []
        for line in out.splitlines():
            if ":" in line and line.strip().startswith(("0", "f")):
                vals += [int(v, 16) for v in line.split(":", 1)[1].split()]
        return vals[:n]


def start_qemu(args, work, extra):
    serial_link = os.path.join(work, "uart0")
    monitor = os.path.join(work, "monitor.sock")
    cmd = [
        args.qemu, "-M", "xlnx-versal-virt", "-m", "2G",
        "-display", "none",
        "-chardev", f"pty,id=uart0,path={serial_link}",
        "-serial", "chardev:uart0",
        "-monitor", f"unix:{monitor},server,nowait",
        # Start halted: QEMU drops UART output while nobody has the pty open.
        "-S",
    ] + extra
    log = open(os.path.join(args.out, "qemu.log"), "wb")
    print("[qemu] " + " ".join(cmd), flush=True)
    proc = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
    if not wait_for(serial_link, 30) or not wait_for(monitor, 30):
        proc.kill()
        log.close()
        sys.stderr.write(open(os.path.join(args.out, "qemu.log"), errors="replace").read())
        sys.exit("QEMU did not create its UART pty / monitor socket")
    return proc, serial_link, monitor


def stop(proc):
    try:
        os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(10)
    except Exception:
        proc.kill()


def capture_serial(path, seconds, monitor=None, until=None):
    """Read UART0 for up to `seconds` (or until `until` appears), resuming QEMU once open."""
    fd = os.open(path, os.O_RDONLY | os.O_NOCTTY | os.O_NONBLOCK)
    subprocess.run(["stty", "-F", path, "raw", "-echo"], check=False)
    if monitor:
        Monitor(monitor).cmd("cont")
    buf, end = b"", time.time() + seconds
    while time.time() < end and not (until and until in buf):
        try:
            buf += os.read(fd, 4096)
        except BlockingIOError:
            time.sleep(0.05)
    os.close(fd)
    return buf


def first_light(args, work):
    extra = ["-device", f"loader,file={args.first_light},cpu-num=0"]
    proc, serial, monitor = start_qemu(args, work, extra)
    try:
        out = capture_serial(serial, args.seconds, monitor)
        mon = Monitor(monitor)
        a = mon.words(HANDSHAKE, 4)
        time.sleep(1)
        b = mon.words(HANDSHAKE, 4)
    finally:
        stop(proc)
    open(os.path.join(args.out, "uart0.log"), "wb").write(out)
    print(f"[first-light] handshake @ {HANDSHAKE:#x}: {[hex(v) for v in a]} then {[hex(v) for v in b]}")
    print(f"[first-light] UART0 output ({len(out)} B): {out[:200]!r}")
    ok = len(a) == 4 and a[0] == APU_MAGIC and b[1] > a[1] and a[2] > 0
    print(f"[first-light] {'PASS' if ok else 'FAIL'}: magic, heartbeat advancing, UART0 accepted characters")
    return ok


def boot(args, work):
    ddr = args.ddr or os.path.join(work, "ddr.img")
    with open(ddr, "wb") as f:
        f.truncate(DDR_SIZE)
    if args.vfpga_mock is not None:
        # Example 14's axi_ctrl: magic, then four 64-bit verdict words (done=0: R5 not bound).
        with open(ddr, "r+b") as f:
            f.seek(args.vfpga_mock)
            f.write(struct.pack("<10I", R5VP_MAGIC, 0, 0, 0, 0, 0, 0, 0, 0, 0))
    extra = [
        "-object", f"memory-backend-file,id=ddr,size=2G,mem-path={ddr},share=on",
        "-machine", "memory-backend=ddr",
        "-dtb", args.board_dtb,
    ] + (["-device", f"loader,file={args.tfa},cpu-num=0",
           "-device", f"loader,file={args.uboot}"] if args.tfa else
          ["-device", f"loader,file={args.uboot},cpu-num=0"])
    proc, serial, monitor = start_qemu(args, work, extra)
    ok = True
    try:
        # Firmware and U-Boot output up to the first prompt.
        out = capture_serial(serial, args.seconds, monitor, until=b"Versal> ")
        open(os.path.join(args.out, "uart0-firmware.log"), "wb").write(out)
        sys.stdout.write(out.decode(errors="replace"))
        ok = b"Versal> " in out
        if ok and args.boot_tool:
            cmd = [args.boot_tool, "--ddr-file", ddr, "--tty", serial,
                   "--log", os.path.join(args.out, "console.log")] + args.tool_args
            if args.vfpga_mock is not None:
                cmd += ["--vfpga-file", ddr, "--vfpga-offset", hex(args.vfpga_mock),
                        "--vfpga-a72-addr", hex(args.vfpga_mock)]
            print("[host] " + " ".join(cmd), flush=True)
            ok = subprocess.run(cmd, timeout=args.timeout).returncode == 0
    finally:
        stop(proc)
    print(f"[boot] {'PASS' if ok else 'FAIL'}")
    return ok


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("mode", choices=["first-light", "boot"])
    ap.add_argument("--qemu", default="qemu-system-aarch64")
    ap.add_argument("--out", default=".")
    ap.add_argument("--first-light")
    ap.add_argument("--tfa")
    ap.add_argument("--uboot")
    ap.add_argument("--board-dtb")
    ap.add_argument("--ddr", help="DDR backing file (default: a temporary file)")
    ap.add_argument("--boot-tool")
    ap.add_argument("--vfpga-mock", type=lambda v: int(v, 0))
    ap.add_argument("--seconds", type=float, default=10)
    ap.add_argument("--timeout", type=float, default=1800)
    ap.add_argument("tool_args", nargs="*", help="extra boot tool arguments (after --)")
    args = ap.parse_args()
    os.makedirs(args.out, exist_ok=True)
    work = tempfile.mkdtemp(prefix="v80-apu-qemu-")
    try:
        ok = first_light(args, work) if args.mode == "first-light" else boot(args, work)
    finally:
        shutil.rmtree(work, ignore_errors=True)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
