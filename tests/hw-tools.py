"""Hardware tools at their command boundaries, on a fake sysfs with stub commands.

Usage: python3 tests/hw-tools.py <repository-root>
Like driver-deployment.py, the fixture relocates literal sysfs paths in copies
of the tools. Commands that would change the host only log to "mutations".
"""

import contextlib
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(sys.argv.pop(1)).resolve()
V80 = "0000:81:00.0"
V80_PORT = "0000:80:01.1"
U280 = "0000:e1:00.0"
U280_PORT = "0000:e0:03.1"
V80_MODALIAS = "pci:v000010EEd0000B03Fsv000010EEsd00000000bc12sc00i00"
V80_ALIAS = "pci:v000010EEd0000B03Fsv*sd*bc*sc*i*"
VERSAL = "coyote_driver_versal"
RUNNING = "6.18.69"

FACTS = {
    "rose": {
        "defaultFpga": "u280",
        "fpgas": {
            "v80": {
                "board": "v80",
                "bdf": V80,
                "targetPlatform": "versal",
                "partHint": "xcv80",
                "jtagTarget": "XFL1EZVSAG4SA",
                "hwServerPort": "3122",
                "rootPort": V80_PORT,
                "rescanMethod": "root-port",
                "uarts": [
                    {"device": "/dev/serial/by-id/usb-Xilinx_A-V80-if01-port0"},
                    {
                        "device": "/dev/serial/by-id/usb-Xilinx_A-V80-if02-port0",
                        "role": "uart0",
                    },
                ],
                "otherFpgas": [{"name": "u280", "bdf": U280}],
            },
            "u280": {
                "board": "u280",
                "bdf": U280,
                "rootPort": U280_PORT,
                "otherFpgas": [{"name": "v80", "bdf": V80}],
            },
        },
    },
}


class Fixture(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.sys = self.root / "sys"
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.log = self.root / "mutations"
        self.record = self.root / "record"
        self.facts = self.root / "facts.json"
        self.facts.write_text(json.dumps(FACTS))
        self.endpoint = self.device(V80, V80_PORT, V80_MODALIAS)
        self.device(
            U280, U280_PORT, "pci:v000010EEd0000913Fsv000010EEsd00000000bc12sc00i00"
        )
        self.ko = self.root / "coyote_driver_versal.ko"
        self.ko.touch()
        self.image = self.root / "cyt_top.pdi"
        self.image.touch()
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:{os.environ['PATH']}",
            FIXTURE=str(self.root),
            LOG=str(self.log),
            RECORD=str(self.record),
            COYOTE_HOST_NAME="rose",
            COYOTE_NIX_BOARD_FACTS=str(self.facts),
            NAME=VERSAL,
            ALIASES=V80_ALIAS,
            VERMAGIC=f"{RUNNING} SMP preempt mod_unload ",
            RELEASE=RUNNING,
            COYOTE_NIX_INSERT_DRIVER_READY_TIMEOUT_S="0",
        )
        for key in (
            "FPGA_BDF",
            "FDEV_NAME",
            "TARGET_PLATFORM",
            "COYOTE_NIX_TARGET_PLATFORM",
            "COYOTE_NIX_PLATFORM",
            "FPGA_PART_HINT",
            "FPGA_ROOT_PORT",
            "FPGA_NIX_HOT_RESET_RESCAN_METHOD",
            "FPGA_JTAG_TARGET",
            "FPGA_NIX_HW_SERVER_PORT",
            "COYOTE_NIX_HW_SERVER_PORT",
            "HW_SERVER_PORT",
            "COYOTE_NIX_UARTS",
            "COYOTE_NIX_OTHER_FPGAS",
            "COYOTE_NIX_BOARD",
            "COYOTE_DRIVER_ARGS",
            "COYOTE_DRIVER_KO",
            "IMAGE_HINT",
            "FPGA_BITSTREAM",
            "COYOTE_NIX_FACTS_REPORTED",
        ):
            self.env.pop(key, None)
        common = (ROOT / "nix/tools/coyote-common.sh").read_text()
        common += (
            f'\nresolve_default_driver_ko_from_package() {{ echo "{self.ko}"; }}\n'
        )
        self.common = common
        for tool in (
            "deploy-hw",
            "insert-driver",
            "unload-driver",
            "program-cli",
            "hot-reset",
        ):
            body = (ROOT / f"nix/tools/{tool}.sh").read_text()
            prefix = ""
            if tool == "hot-reset":
                prefix = f'fpga_nix_hot_reset="{self.bin}/fpga-nix-hot-reset"\n'
            if tool == "program-cli":
                prefix = "export COYOTE_NIX_IN_XILINX_DEVSHELL=1\n"
            self.script(tool, self.relocate(common + prefix + body))
        # A module's vermagic is $VERMAGIC unless <ko>.vermagic says otherwise.
        self.script(
            "modinfo",
            'case "$2" in\nname) printf "%s\\n" "$NAME";;\n'
            'vermagic) if [ -f "$3.vermagic" ]; then cat "$3.vermagic"; '
            'else printf "%s\\n" "$VERMAGIC"; fi;;\n'
            'alias) printf "%s\\n" "$ALIASES";;\nesac',
        )
        self.script("uname", 'printf "%s\\n" "$RELEASE"')
        self.script("sudo", 'echo "sudo $*" >> "$FIXTURE/sudo-log"; exec "$@"')
        self.script("id", "echo 1000")
        self.script(
            "rmmod",
            '''echo "rmmod $*" >> "$LOG"
for endpoint in "$FIXTURE/sys/bus/pci/drivers/$1"/????:??:??.?; do
  [ -L "$endpoint" ] || continue
  rm "$FIXTURE/sys/bus/pci/devices/${endpoint##*/}/driver" "$endpoint"
done
rm -rf "$FIXTURE/sys/module/$1"''',
        )
        # Every step that touches the FPGA records its root port's power/control.
        power = (
            'echo "$(basename "$0") $(cat "$FIXTURE/sys/bus/pci/devices/$PORT/power/control")"'
            ' >> "$FIXTURE/power"\n'
        )
        self.env["PORT"] = V80_PORT
        self.script(
            "insmod",
            power
            + """echo "insmod $*" >> "$LOG"
mkdir -p "$FIXTURE/sys/module/$NAME" "$FIXTURE/sys/bus/pci/drivers/$NAME"
ln -s "$FIXTURE/sys/bus/pci/drivers/$NAME" "$FIXTURE/sys/bus/pci/devices/$FPGA_BDF/driver"
ln -s "$FIXTURE/sys/bus/pci/devices/$FPGA_BDF" "$FIXTURE/sys/bus/pci/drivers/$NAME/$FPGA_BDF"
if [ -n "${INSMOD_ALSO_BINDS:-}" ]; then fixture-bind "$INSMOD_ALSO_BINDS" "$NAME"; fi""",
        )
        # HOT_RESET_BIND="<bdf> <driver>" models a driver probing a function after the rescan.
        self.script(
            "fpga-nix-hot-reset",
            power
            + """echo "fpga-nix-hot-reset $*" >> "$LOG"
if [ -n "${HOT_RESET_BIND:-}" ]; then fixture-bind $HOT_RESET_BIND; fi""",
        )
        self.script(
            "fixture-bind",
            '''mkdir -p "$FIXTURE/sys/bus/pci/drivers/$2" "$FIXTURE/sys/module/$2"
ln -s "$FIXTURE/sys/bus/pci/drivers/$2" "$FIXTURE/sys/bus/pci/devices/$1/driver"
ln -s "$FIXTURE/sys/bus/pci/devices/$1" "$FIXTURE/sys/bus/pci/drivers/$2/$1"''',
        )
        self.script(
            "program-fpga",
            power
            + '''echo "program-fpga $*" >> "$LOG"
for var in FPGA_JTAG_TARGET FPGA_NIX_HW_SERVER_PORT FPGA_PART_HINT FDEV_NAME; do
  echo "$var=${!var:-}" >> "$RECORD"
done
eval "${PROGRAM_HOOK:-:}"''',
        )
        self.script("set-hugepages", power + 'echo "set-hugepages $*" >> "$LOG"')

    def relocate(self, text):
        text = text.replace("/run/current-system", f"{self.root}/current-system")
        return text.replace("/sys/", f"{self.sys}/")

    def device(self, bdf, port, modalias):
        path = self.sys / "devices" / f"pci{port[:7]}" / port / bdf
        path.mkdir(parents=True)
        (path / "modalias").write_text(modalias + "\n")
        (path / "vendor").write_text("0x10ee\n")
        # The root port, runtime-suspendable as the kernel's PCIe port driver leaves it.
        (path.parent / "power").mkdir()
        (path.parent / "power/control").write_text("auto\n")
        (path.parent / "vendor").write_text("0x1022\n")
        (path.parent / "class").write_text("0x060400\n")
        devices = self.sys / "bus/pci/devices"
        devices.mkdir(parents=True, exist_ok=True)
        (devices / port).symlink_to(path.parent)
        (devices / bdf).symlink_to(path)
        return devices / bdf

    def bind(self, bdf, owner):
        driver = self.sys / "bus/pci/drivers" / owner
        driver.mkdir(parents=True, exist_ok=True)
        endpoint = self.sys / "bus/pci/devices" / bdf
        (endpoint / "driver").symlink_to(driver)
        (driver / bdf).symlink_to(endpoint)
        (self.sys / "module" / owner).mkdir(parents=True, exist_ok=True)

    def binding(self, bdf):
        link = self.sys / "bus/pci/devices" / bdf / "driver"
        return link.resolve().name if link.is_symlink() else None

    def script(self, name, body):
        path = self.bin / name
        path.write_text(f"#!{shutil.which('bash')}\nset -euo pipefail\n" + body + "\n")
        path.chmod(0o755)

    def run_tool(self, tool, *args, rc=0):
        result = subprocess.run(
            [str(self.bin / tool), *map(str, args)],
            env=self.env,
            text=True,
            capture_output=True,
            timeout=20,
        )
        output = result.stdout + result.stderr
        if rc is None:
            self.assertNotEqual(result.returncode, 0, output)
        else:
            self.assertEqual(result.returncode, rc, output)
        return result

    def mutations(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def recorded(self):
        lines = self.record.read_text().splitlines() if self.record.exists() else []
        return dict(line.split("=", 1) for line in lines)

    def deploy(self, *args, rc=0):
        # Claims are covered by deploy-reservations.py.
        return self.run_tool("deploy-hw", "--no-claim", *args, self.image, rc=rc)


class BoardFacts(Fixture):
    def test_deploy_uses_the_boards_facts_and_reports_their_source(self):
        result = self.deploy("--board", "v80")
        self.assertEqual(
            self.mutations(),
            [
                f"fpga-nix-hot-reset --rescan root-port {V80}",
                f"program-fpga {self.image}",
                f"fpga-nix-hot-reset --rescan root-port {V80}",
                "set-hugepages ",
                f"insmod {self.ko}",
            ],
        )
        self.assertEqual(
            self.recorded(),
            {
                "FPGA_JTAG_TARGET": "XFL1EZVSAG4SA",
                "FPGA_NIX_HW_SERVER_PORT": "3122",
                "FPGA_PART_HINT": "xcv80",
                "FDEV_NAME": "v80",
            },
        )
        self.assertEqual(self.binding(V80), VERSAL)
        self.assertIn("Board facts for v80 on rose (--board)", result.stderr)
        for fact, value in (
            ("bdf", V80),
            ("root-port", V80_PORT),
            ("rescan", "root-port"),
            ("uarts", "if02-port0(uart0)"),
            ("other-fpgas", U280),
        ):
            line = next(
                line
                for line in result.stderr.splitlines()
                if line.split()[:1] == [fact]
            )
            self.assertIn(value, line)
            self.assertIn("doctor-cluster-xilinx rose.v80", line)

    def test_explicit_values_win_and_the_difference_is_reported(self):
        self.env["FPGA_JTAG_TARGET"] = "other-cable"
        result = self.deploy(
            "--board", "v80", "--rescan", "endpoint", "--hw-server-port=3125"
        )
        self.assertIn(f"fpga-nix-hot-reset --rescan endpoint {V80}", self.mutations())
        self.assertEqual(self.recorded()["FPGA_JTAG_TARGET"], "other-cable")
        self.assertEqual(self.recorded()["FPGA_NIX_HW_SERVER_PORT"], "3125")
        rescan = next(
            line
            for line in result.stderr.splitlines()
            if line.split()[:1] == ["rescan"]
        )
        self.assertIn("--rescan; doctor-cluster-xilinx rose.v80 has root-port", rescan)
        jtag = next(
            line
            for line in result.stderr.splitlines()
            if line.split()[:1] == ["jtag-target"]
        )
        self.assertIn(
            "FPGA_JTAG_TARGET; doctor-cluster-xilinx rose.v80 has XFL1EZVSAG4SA", jtag
        )

    def test_unknown_board_or_host_fails_before_any_change(self):
        result = self.deploy("--board", "agilex7", rc=None)
        self.assertIn("no FPGA agilex7 on host rose", result.stderr)
        self.env["COYOTE_HOST_NAME"] = "clara"
        self.deploy("--board", "v80", rc=None)
        self.assertEqual(self.mutations(), [])

    def test_without_facts_a_board_name_is_an_error(self):
        self.env.pop("COYOTE_NIX_BOARD_FACTS")
        self.deploy("--board", "v80", rc=None)
        self.assertEqual(self.mutations(), [])

    def test_wrong_root_port_stops_every_tool_before_any_change(self):
        # A BDF that does not sit below the board's root port, as with a stale BDF fact.
        for tool, args in (
            ("deploy-hw", [self.image]),
            ("hot-reset", []),
            ("unload-driver", []),
            ("insert-driver", [self.ko]),
        ):
            with self.subTest(tool=tool):
                result = self.run_tool(
                    tool, "--board", "v80", "--bdf", U280, *args, rc=None
                )
                self.assertIn(f"not below root port {V80_PORT}", result.stderr)
        self.assertEqual(self.mutations(), [])

    def test_hot_reset_takes_the_endpoint_and_rescan_method_from_the_board(self):
        self.run_tool("hot-reset", "--board", "v80")
        self.assertEqual(
            self.mutations(), [f"fpga-nix-hot-reset --rescan root-port {V80}"]
        )
        self.log.unlink()
        self.run_tool("hot-reset", "--board", "u280", "--no-root-port-retry")
        self.assertEqual(
            self.mutations(), [f"fpga-nix-hot-reset --no-root-port-retry {U280}"]
        )

    def test_program_cli_takes_programming_facts_from_the_board(self):
        self.run_tool("program-cli", "--board", "v80", self.image)
        self.assertEqual(self.mutations(), [f"program-fpga {self.image}"])
        self.assertEqual(self.recorded()["FPGA_JTAG_TARGET"], "XFL1EZVSAG4SA")
        self.assertEqual(self.recorded()["FPGA_NIX_HW_SERVER_PORT"], "3122")

    def test_without_a_board_the_environment_still_works(self):
        self.env.update(FPGA_BDF=V80, TARGET_PLATFORM="versal")
        result = self.deploy()
        self.assertIn(f"fpga-nix-hot-reset {V80}", self.mutations())
        self.assertIn("no --board", result.stderr)


class Driver(Fixture):
    def other_kernel_driver(self):
        ko = self.root / "other-kernel" / "coyote_driver_versal.ko"
        ko.parent.mkdir()
        ko.touch()
        Path(str(ko) + ".vermagic").write_text("6.18.71 SMP preempt mod_unload \n")
        return ko

    def test_explicit_driver_replaces_the_package(self):
        ko = self.root / "explicit" / "coyote_driver_versal.ko"
        ko.parent.mkdir()
        ko.touch()
        result = self.deploy("--board", "v80", "--driver", ko)
        self.assertEqual(self.mutations()[-1], f"insmod {ko}")
        self.assertIn(f"Driver module: {ko} (--driver)", result.stderr)
        self.log.unlink()
        self.run_tool("unload-driver", "--board", "v80")
        self.env["COYOTE_DRIVER_KO"] = str(ko)
        self.deploy("--board", "v80")
        self.assertEqual(self.mutations()[-1], f"insmod {ko}")

    def test_default_driver_is_the_package(self):
        result = self.deploy("--board", "v80")
        self.assertEqual(self.mutations()[-1], f"insmod {self.ko}")
        self.assertIn("(package coyote-driver-versal-rose)", result.stderr)

    def test_wrong_kernel_driver_fails_before_any_change_and_says_what_to_do(self):
        ko = self.other_kernel_driver()
        modules = self.root / "current-system/kernel-modules/lib/modules/6.18.71"
        modules.mkdir(parents=True)
        self.script(
            "nixos-version",
            'if [ "${1:-}" = --configuration-revision ]; then '
            "echo a6f9e29; else echo 26.05.20261228.9cbe23d; fi",
        )
        self.bind(V80, VERSAL)
        result = self.deploy("--board", "v80", "--driver", ko, rc=None)
        self.assertEqual(self.mutations(), [])
        self.assertEqual(self.binding(V80), VERSAL)
        for text in (
            "built for kernel 6.18.71, but this host runs 6.18.69",
            f"module:          {ko} (--driver)",
            "kernel 6.18.71 (/run/current-system)".replace(
                "/run/current-system", f"{self.root}/current-system"
            ),
            "configuration revision a6f9e29",
            "reboot into the current system's kernel 6.18.71",
            "update doctor-cluster-config",
            "--driver <ko> or COYOTE_DRIVER_KO=<ko>",
        ):
            self.assertIn(text, result.stderr)

    def test_wrong_kernel_message_without_nixos_details(self):
        ko = self.other_kernel_driver()
        result = self.run_tool("insert-driver", "--board", "v80", ko, rc=None)
        self.assertEqual(self.mutations(), [])
        self.assertIn(f"module:          {ko} (argument)", result.stderr)
        self.assertNotIn("reboot", result.stderr)


class Bindings(Fixture):
    def test_foreign_driver_after_a_rescan_stops_the_deployment_without_unbinding(self):
        self.env["HOT_RESET_BIND"] = f"{V80} loom_coyote"
        result = self.deploy("--board", "v80", rc=None)
        self.assertEqual(
            self.mutations(), [f"fpga-nix-hot-reset --rescan root-port {V80}"]
        )
        self.assertEqual(self.binding(V80), "loom_coyote")
        self.assertIn(f"{V80} is bound to loom_coyote", result.stdout + result.stderr)

    def test_changed_binding_of_another_fpga_stops_the_deployment(self):
        self.env["HOT_RESET_BIND"] = f"{U280} xclmgmt"
        result = self.deploy("--board", "v80", rc=None)
        self.assertEqual(
            self.mutations(), [f"fpga-nix-hot-reset --rescan root-port {V80}"]
        )
        self.assertEqual(self.binding(U280), "xclmgmt")
        self.assertIn("other FPGAs' bindings changed", result.stdout + result.stderr)
        self.assertIn(f"{U280} none", result.stderr)
        self.assertIn(f"{U280} xclmgmt", result.stderr)

    def test_driver_insertion_that_takes_another_fpga_fails(self):
        self.env["INSMOD_ALSO_BINDS"] = U280
        result = self.deploy("--board", "v80", rc=None)
        self.assertEqual(self.mutations()[-1], f"insmod {self.ko}")
        self.assertEqual(self.binding(U280), VERSAL)
        self.assertIn("bindings changed after driver insertion", result.stderr)

    def test_unchanged_bindings_are_reported(self):
        self.bind(U280, "loom_coyote")
        result = self.deploy("--board", "v80")
        self.assertIn(f"{U280} loom_coyote", result.stderr)
        self.assertIn("Other FPGAs after driver insertion: unchanged.", result.stderr)

    def test_unlisted_fpgas_are_recorded_and_expected_drivers_compared(self):
        self.device(
            "0000:c1:00.0", "0000:c0:01.1", "pci:v000010EEd00005048sv0sd0bc12sc00i00"
        )
        self.env["COYOTE_NIX_OTHER_FPGAS"] = f"{U280}=loom_coyote"
        result = self.run_tool("hot-reset", "--board", "v80")
        self.assertIn("0000:c1:00.0 none", result.stderr)
        self.assertIn(
            f"Note: {U280} is none, but the board facts expect loom_coyote.",
            result.stderr,
        )

    def test_hot_reset_alone_accepts_a_coyote_driver_but_not_another(self):
        self.env["HOT_RESET_BIND"] = f"{V80} {VERSAL}"
        self.run_tool("hot-reset", "--board", "v80")
        (self.sys / "bus/pci/devices" / V80 / "driver").unlink()
        self.env["HOT_RESET_BIND"] = f"{V80} vfio-pci"
        result = self.run_tool("hot-reset", "--board", "v80", rc=None)
        self.assertEqual(self.binding(V80), "vfio-pci")
        self.assertIn("Stopping without unbinding it", result.stderr)


class DryRun(Fixture):
    def assert_untouched(self):
        self.assertEqual(self.mutations(), [])
        self.assertFalse((self.root / "sudo-log").exists())

    def test_deploy_prints_every_change_and_runs_none(self):
        self.bind(V80, VERSAL)
        result = self.deploy("--board", "v80", "--dry-run")
        self.assert_untouched()
        self.assertEqual(self.binding(V80), VERSAL)
        power = self.sys / "bus/pci/devices" / V80_PORT / "power/control"
        self.assertEqual(power.read_text(), "auto\n")
        lines = result.stdout.splitlines()
        expected = [
            f"would run: sudo rmmod {VERSAL}",
            f"would run: echo on | sudo tee {power}",
            f"would run: hot-reset --rescan root-port {V80}",
            f"would run: program-fpga {self.image}",
            f"would run: hot-reset --rescan root-port {V80}",
            "would run: sudo sysctl -w vm.nr_hugepages=1024",
            f"would run: sudo insmod {self.ko}",
            f"would run: echo auto | sudo tee {power}",
        ]
        self.assertEqual(
            [line for line in lines if line.startswith("would run:")], expected
        )
        self.assertIn(f"hot reset of port {V80_PORT}, then rescan", result.stdout)
        self.assertIn("hw_server port 3122", result.stdout)
        self.assertIn("JTAG target XFL1EZVSAG4SA", result.stdout)

    def test_network_image_shows_driver_arguments(self):
        self.image = self.root / "cyt_top_tcp.pdi"
        self.image.touch()
        self.env["COYOTE_DRIVER_ARGS"] = "ip_addr=0x0A000003 mac_addr=000A350E24E6"
        result = self.deploy("--board", "v80", "--dry-run")
        self.assert_untouched()
        self.assertIn("would run: sudo modprobe ice", result.stdout)
        self.assertIn(
            f"would run: sudo insmod {self.ko} ip_addr=0x0A000003 mac_addr=000A350E24E6",
            result.stdout,
        )

    def test_dry_run_fails_where_a_real_run_would(self):
        ko = self.root / "old" / "coyote_driver_versal.ko"
        ko.parent.mkdir()
        ko.touch()
        Path(str(ko) + ".vermagic").write_text("6.18.71 SMP preempt mod_unload \n")
        result = self.deploy("--board", "v80", "--driver", ko, "--dry-run", rc=None)
        self.assertIn("built for kernel 6.18.71", result.stderr)
        self.bind(V80, "vfio-pci")
        self.deploy("--board", "v80", "--dry-run", rc=None)
        self.run_tool("hot-reset", "--board", "v80", "--dry-run", rc=None)
        self.run_tool(
            "program-cli",
            "--board",
            "v80",
            "--dry-run",
            self.root / "missing.pdi",
            rc=None,
        )
        self.assert_untouched()

    def test_each_tool_prints_its_change(self):
        self.bind(V80, VERSAL)
        result = self.run_tool("unload-driver", "--board", "v80", "--dry-run")
        self.assertIn(f"would run: sudo rmmod {VERSAL}", result.stdout)
        (self.sys / "bus/pci/devices" / V80 / "driver").unlink()
        (self.sys / "bus/pci/drivers" / VERSAL / V80).unlink()
        (self.sys / "module" / VERSAL).rmdir()
        result = self.run_tool("unload-driver", "--board", "v80", "--dry-run")
        self.assertIn("nothing to unload", result.stdout)
        result = self.run_tool("hot-reset", "--board", "v80", "--dry-run")
        self.assertIn(f"/fpga-nix-hot-reset --rescan root-port {V80}", result.stdout)
        self.assertIn("has no dry run", result.stdout)
        result = self.run_tool("insert-driver", "--board", "v80", "--dry-run", self.ko)
        self.assertIn(f"would run: sudo insmod {self.ko}", result.stdout)
        result = self.run_tool("program-cli", "--board", "v80", "--dry-run", self.image)
        self.assertIn(f"would run: program-fpga {self.image}", result.stdout)
        self.assert_untouched()


class NoDriver(Fixture):
    def test_no_driver_stops_before_insmod_and_insert_driver_finishes(self):
        self.bind(V80, VERSAL)
        result = self.deploy("--board", "v80", "--no-driver")
        self.assertEqual(
            self.mutations(),
            [
                f"rmmod {VERSAL}",
                f"fpga-nix-hot-reset --rescan root-port {V80}",
                f"program-fpga {self.image}",
                f"fpga-nix-hot-reset --rescan root-port {V80}",
                "set-hugepages ",
            ],
        )
        self.assertIsNone(self.binding(V80))
        self.assertIn("insert-driver --bdf", result.stdout)
        self.run_tool("insert-driver", "--board", "v80", "--driver", self.ko)
        self.assertEqual(self.mutations()[-1], f"insmod {self.ko}")
        self.assertEqual(self.binding(V80), VERSAL)

    def test_no_driver_requires_an_unbound_endpoint_after_each_rescan(self):
        self.env["HOT_RESET_BIND"] = f"{V80} {VERSAL}"
        result = self.deploy("--board", "v80", "--no-driver", rc=None)
        self.assertEqual(
            self.mutations(), [f"fpga-nix-hot-reset --rescan root-port {V80}"]
        )
        self.assertIn(f"bound to {VERSAL}, not unbound.", result.stderr)

    def test_no_driver_excludes_driver_and_needs_no_module(self):
        self.deploy("--board", "v80", "--no-driver", "--driver", self.ko, rc=None)
        self.ko.unlink()
        result = self.deploy("--board", "v80", "--no-driver", "--dry-run")
        self.assertIn("skipped (--no-driver)", result.stdout)
        self.assertEqual(self.mutations(), [])


class RootPortPower(Fixture):
    def port_power(self):
        return (
            (self.sys / "bus/pci/devices" / V80_PORT / "power/control")
            .read_text()
            .strip()
        )

    def power_during_steps(self):
        return (self.root / "power").read_text().splitlines()

    def test_deploy_holds_the_root_port_on_until_the_driver_is_inserted(self):
        result = self.deploy("--board", "v80")
        self.assertEqual(
            self.power_during_steps(),
            [
                "fpga-nix-hot-reset on",
                "program-fpga on",
                "fpga-nix-hot-reset on",
                "set-hugepages on",
                "insmod on",
            ],
        )
        self.assertEqual(self.port_power(), "auto")
        self.assertIn(
            f"Restored power/control=auto on root port {V80_PORT}", result.stderr
        )

    def test_without_a_board_the_endpoints_parent_is_held(self):
        self.env.update(FPGA_BDF=V80, TARGET_PLATFORM="versal")
        self.deploy()
        self.assertEqual(
            set(self.power_during_steps()) - {"fpga-nix-hot-reset on"},
            {"program-fpga on", "set-hugepages on", "insmod on"},
        )
        self.assertEqual(self.port_power(), "auto")

    def test_a_port_that_was_on_stays_on(self):
        (self.sys / "bus/pci/devices" / V80_PORT / "power/control").write_text("on\n")
        self.deploy("--board", "v80")
        self.assertEqual(self.port_power(), "on")

    def test_no_driver_restores_the_port_before_stopping(self):
        self.deploy("--board", "v80", "--no-driver")
        self.assertEqual(
            self.power_during_steps(),
            [
                "fpga-nix-hot-reset on",
                "program-fpga on",
                "fpga-nix-hot-reset on",
                "set-hugepages on",
            ],
        )
        self.assertEqual(self.port_power(), "auto")

    def test_failed_programming_restores_the_port(self):
        self.env["PROGRAM_HOOK"] = "exit 1"
        self.deploy("--board", "v80", rc=None)
        self.assertEqual(
            self.power_during_steps(), ["fpga-nix-hot-reset on", "program-fpga on"]
        )
        self.assertEqual(self.port_power(), "auto")
        self.assertNotIn(f"insmod {self.ko}", self.mutations())

    def test_a_signal_during_programming_restores_the_port(self):
        marker = self.root / "programming"
        self.env["PROGRAM_HOOK"] = (
            f'echo $$ > "{marker}.tmp"; mv "{marker}.tmp" "{marker}"; exec sleep 30'
        )
        proc = subprocess.Popen(
            [
                str(self.bin / "deploy-hw"),
                "--no-claim",
                "--board",
                "v80",
                str(self.image),
            ],
            env=self.env,
            text=True,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            start_new_session=True,
        )
        try:
            for _ in range(200):
                if marker.exists() or proc.poll() is not None:
                    break
                subprocess.run(["sleep", "0.05"])
            self.assertTrue(marker.exists(), "programming did not start")
            self.assertEqual(self.port_power(), "on")
            os.killpg(proc.pid, signal.SIGTERM)
            # timeout(1) runs the programmer in its own process group, so it
            # keeps running; deploy-hw keeps the port on until it has ended.
            subprocess.run(["sleep", "0.3"])
            self.assertIsNone(proc.poll())
            self.assertEqual(self.port_power(), "on")
            os.kill(int(marker.read_text()), signal.SIGKILL)
            out, err = proc.communicate(timeout=20)
        finally:
            if marker.exists():
                with contextlib.suppress(ProcessLookupError):
                    os.kill(int(marker.read_text()), signal.SIGKILL)
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
        self.assertEqual(proc.returncode, 143, out + err)
        self.assertEqual(self.port_power(), "auto")
        self.assertNotIn(f"insmod {self.ko}", self.mutations())


if __name__ == "__main__":
    unittest.main()
