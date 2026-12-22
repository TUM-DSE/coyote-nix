#!/usr/bin/env python3
"""Host-side check that vFPGA 0 holds the expected MicroBlossom build.

    vfpga_check.py BDF EXPECTED   (EXPECTED = w8,w12,w16,w20 in hex)

Reads the accelerator's hardware-information words (offsets 8..24 of the
vFPGA user window, BAR4+0x120000) through the BAR4 sysfs resource, as the
A72 would see them at 0x4_0012_0008. The A72 must not access the window
unless the host sees the expected build (a failed M_AXI_FPD read raises an
SError in Linux).
"""
import mmap, os, struct, sys

VFPGA_USER_BAR4 = 0x120000

bdf, expected = sys.argv[1], [int(w, 16) for w in sys.argv[2].split(",")]
dev = f"/sys/bus/pci/devices/{bdf}"
# With no driver bound, memory decode is off after a rescan and every BAR read
# returns all ones. Check BAR4 is live and enable decode (as coyote-v80-apu-boot does).
with open(f"{dev}/config", "r+b") as f:
    cfg = f.read(0x28)
    ven, cmd = struct.unpack_from("<H", cfg, 0)[0], struct.unpack_from("<H", cfg, 4)[0]
    bar4 = struct.unpack_from("<Q", cfg, 0x20)[0] & ~0xF
    res4 = int(open(f"{dev}/resource").read().splitlines()[4].split()[0], 16)
    if ven != 0x10EE or bar4 == 0 or bar4 != res4:
        sys.exit(f"{bdf}: vendor {ven:#06x}, BAR4 config {bar4:#x} != kernel {res4:#x}")
    if not cmd & 0x2:
        f.seek(4)
        f.write(struct.pack("<H", cmd | 0x2))
fd = os.open(f"{dev}/resource4", os.O_RDONLY | os.O_SYNC)
reg = mmap.mmap(fd, 0x1000, mmap.MAP_SHARED, mmap.PROT_READ, offset=VFPGA_USER_BAR4)
words = [struct.unpack_from("<I", reg, 8 + 4 * i)[0] for i in range(4)]
timer = [struct.unpack_from("<I", reg, 0)[0] for _ in range(2)]
got = ",".join(f"{w:08x}" for w in words)
print(f"vFPGA info words: host {got} expected {sys.argv[2]}; timer low word {timer[0]:#x} -> {timer[1]:#x}")
sys.exit(0 if words == expected and timer[0] != timer[1] else 1)
