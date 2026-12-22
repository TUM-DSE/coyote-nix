#!/usr/bin/env python3
"""Validate artifacts and write the plan for the A72 + QShell slots session.

Runs on ian (or the target host) without touching a board. Writes
<out>/plan.json with SHA-256 hashes of everything the session uses;
session_a72.sh re-checks them.

  prepare_a72.py --shell PKG --boot-image PKG --app PKG --out DIR [--board amy|rose]
  prepare_a72.py --early --shell PKG --boot-image PKG --out DIR --board rose

--early plans the shell-only session: A72 Linux, A72 reads of the shell
registers, each slot's TLB windows and QShell's control identity, host d3 in
slot 0 (the gateway) and a slot-0 reload while the A72 polls slots 1 and 2.

The A72 shell package provides the routed timing reports, the initial
partials and the compatibility id; the boot image package provides the
programmed PDI (the shell's base PDI plus the A72 boot chain). Only the app
package's slot-2 MicroBlossom partial is catalogued (its other slots keep the
shell's d3 / d9); slot 2's loopback is the shell's own partial. The app package
must pass the same static-clock gate as the shell.

Reuses the multi-slot session's checks (../../mixed-slot-v80/hw-multislot).
"""
import argparse
import importlib.util
import json
import re
import subprocess
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
WORKSPACE = HERE.parents[2]
MULTI = WORKSPACE / ".build/mixed-slot-v80/hw-multislot"
MBHW = WORKSPACE / ".build/a72/microblossom-hw"

spec = importlib.util.spec_from_file_location("multislot_prepare", MULTI / "prepare.py")
ms = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ms)
sha, die, store_path, read_hex, run_gate = ms.sha, ms.die, ms.store_path, ms.read_hex, ms.run_gate

A72_BASE = 0x4_0000_0000
SLOT_USER = lambda r: 0x100000 + r * 0x40000 + 0x20000  # noqa: E731 (Coyote BAR4 layout)
MB_SLOT = 2

_classify = ms.classify_region


def classify_region(source, region):
    d = source / "src/app" / f"region_{region}"
    if list(d.glob("source_*/hdl/microblossom_a72_application.sv")):
        return "microblossom"
    return _classify(source, region)


ms.classify_region = classify_region

BOARDS = {
    "amy": {"host": "amy", "jtag_target": "XFL1A3A2MN3U",
            "ttys": ["/dev/ttyUSB1", "/dev/ttyUSB2", "/dev/ttyUSB3"]},
    "rose": {"host": "rose", "jtag_target": "XFL1EZVSAG4S",
             "ttys": ["/dev/ttyUSB1", "/dev/ttyUSB2", "/dev/ttyUSB3"]},
}


def env_file(path):
    out = {}
    for line in Path(path).read_text().splitlines():
        m = re.match(r"^([A-Z0-9_]+)=(.*)$", line)
        if m:
            out[m.group(1)] = m.group(2)
    return out


SOURCE_ENDPOINT = 100


def manifest_rows(config, during=False):
    """QShell streams for the regions that carry records (None = no stream).

    Columns: endpoint, slot, source, correction endpoint, capability, context,
    syndrome schema, correction schema, request file, expected file, response
    bound. Corrections return to the syndrome source endpoint; any other
    endpoint is rejected (CORRECTION_DESTINATION_MISMATCH).
    """
    rows = []
    for region in reversed(range(len(config))):
        app = config[region]
        if app is None:
            continue
        syn, cor, bound = ms.APP_STREAM[app]
        prefix = "during-" if during else ""
        rows.append([region + 1, region, SOURCE_ENDPOINT, SOURCE_ENDPOINT, 301 + region, 401 + region, syn, cor,
                     f"{prefix}{app}-requests.hex", f"{prefix}{app}-expected.hex", bound])
    return "".join("\t".join(map(str, r)) + "\n" for r in rows)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--shell", required=True)
    ap.add_argument("--boot-image", required=True)
    ap.add_argument("--app")
    ap.add_argument("--early", action="store_true")
    ap.add_argument("--out", required=True, type=Path)
    ap.add_argument("--board", choices=sorted(BOARDS), default="amy")
    ap.add_argument("--fpgahog-on-host", default=None)
    ap.add_argument("--fixtures", type=Path, default=MULTI / "fixtures-sim/fixtures")
    ap.add_argument("--mb-artifacts", type=Path, default=MBHW / "artifacts.env")
    ap.add_argument("--mb-repeat", type=int, default=500)
    ap.add_argument("--mb-swap-repeat", type=int, default=20000)  # ~4M decodes, ~30 s
    r = MULTI / "roots"
    ap.add_argument("--qshell-host", default=str(HERE.parent / "roots/qshell-host"))
    ap.add_argument("--driver", default=str(HERE.parent / "driver/rose-6.18.68"))
    ap.add_argument("--restore-shell", default=str(r / "restore-652"))
    ap.add_argument("--program-cli", default=str(r / "program-cli"))
    ap.add_argument("--fpgahog", default=str(r / "fpgahog"))
    ap.add_argument("--reconfigure-app", default=str(r / "reconfigure-app"))
    ap.add_argument("--set-hugepages", default=str(r / "set-hugepages"))
    ap.add_argument("--python", default=str(r / "python"))
    ap.add_argument("--utils", default=str(r / "utils"))
    args = ap.parse_args()

    out = args.out.resolve()
    if out.exists():
        die(f"{out} exists; use a new session directory")
    shell = store_path(args.shell)
    boot = store_path(args.boot_image)
    if args.early == bool(args.app):
        die("pass exactly one of --app (full session) or --early (shell only)")
    app = store_path(args.app) if args.app else None
    compat = (shell / "metadata/compatibility-id").read_text().strip()
    boot_pdi = boot / "bitstreams/cyt_top_apu.pdi"
    if not boot_pdi.is_file():
        die(f"{boot_pdi} missing")
    # The boot image must be built from this shell's base PDI.
    bif = (boot / "bitstreams/cyt_top_apu.bif").read_text()
    if "type=bootimage, file=base.pdi" not in bif or "core=a72-0" not in bif:
        die("boot image BIF does not combine a base PDI with the A72 boot chain")
    if not (shell / "bitstreams/cyt_top_base.pdi").is_file():
        die("shell has no cyt_top_base.pdi (bitgen without the A72 image assembly)")
    gate = run_gate(shell)
    if gate["gate"] == "malformed":
        die(f"timing gate could not read the shell reports: {gate.get('error')}")

    catalogue = ms.package_partials(shell, "shell", compat)
    app_gate = None
    if app:
        part = ms.package_partials(app, "app", compat)[MB_SLOT]
        if part["app"] != "microblossom":
            die(f"app package has {part['app']} in slot {MB_SLOT}, expected microblossom")
        part["selected_region_only"] = True
        catalogue.append(part)
        app_gate = run_gate(app)
        if app_gate["gate"] != "pass":
            die(f"app package fails the static-clock gate: {app_gate.get('reasons') or app_gate.get('error')}")
    covered = {}
    for c in catalogue:
        covered.setdefault(c["region"], set()).add(c["app"])
    initial = [c["app"] for c in catalogue if c["package"] == str(shell)]
    if initial != ["d3", "d9", "loopback"]:
        die(f"shell initial slots are {initial}, expected d3/d9/loopback")
    if app and not {"microblossom", "loopback"} <= covered.get(MB_SLOT, set()):
        die(f"slot {MB_SLOT} needs MicroBlossom (app) and loopback (shell): {covered}")

    restore = store_path(args.restore_shell)
    restore_gate = run_gate(restore)
    if restore_gate["gate"] != "pass":
        die(f"restore shell fails the static-clock gate: {restore_gate.get('reasons')}")

    driver = store_path(args.driver)
    kos = list(driver.glob("*.ko")) or list(driver.glob("lib/modules/*/extra/*.ko"))
    if len(kos) != 1:
        die(f"expected one .ko in {driver}, found {kos}")
    ko = kos[0].resolve()

    tools = {}
    for name, root, binary in [("program_cli", args.program_cli, "program-cli"), ("fpgahog", args.fpgahog, "fpgahog"),
                               ("reconfigure_app", args.reconfigure_app, "reconfigure-app"),
                               ("set_hugepages", args.set_hugepages, "set-hugepages"),
                               ("qshell", args.qshell_host, "qshell"), ("python", args.python, "python3")]:
        p = store_path(root) / "bin" / binary
        if not p.is_file():
            die(f"{p} missing")
        tools[name] = str(p)
    tools["utils"] = str(store_path(args.utils) / "bin")
    host_only = []
    if args.fpgahog_on_host:
        tools["fpgahog"] = args.fpgahog_on_host.rstrip("/") + "/bin/fpgahog"
        host_only.append("fpgahog")
    help_text = subprocess.run([tools["qshell"], "mixed-replay", "--help"], capture_output=True, text=True).stdout
    for flag in ("--manifest", "--setup", "--setup-only", "--packed-return", "--output"):
        if flag not in help_text:
            die(f"qshell mixed-replay lacks {flag}")

    mb = env_file(args.mb_artifacts)
    bundle = store_path(mb["BUNDLE"])
    for key in ("BOOT", "REFERENCE", "CPIO"):
        if not Path(mb[key]).is_file():
            die(f"{mb[key]} missing")
    tools["boot"] = mb["BOOT"]
    if sha(bundle / "initramfs.cpio") != mb["INITRAMFS_SHA256"] or \
            sha(bundle / "share/expected.txt") != mb["EXPECTED_SHA256"] or \
            sha(bundle / "share/cases.defects") != mb["CASES_SHA256"] or \
            sha(MBHW / "mb-run") != mb["MB_RUN_SHA256"]:
        die("MicroBlossom Linux bundle does not match its recorded hashes")

    fx = {}
    for name in ("d3", "d9", "loopback"):
        req, exp = args.fixtures / f"{name}-requests.hex", args.fixtures / f"{name}-expected.hex"
        rq, ex = read_hex(req), read_hex(exp)
        if len(rq) != len(ex) or not rq:
            die(f"fixture {name}: {len(rq)} requests vs {len(ex)} expected")
        fx[name] = {"requests": rq, "expected": ex}

    out.mkdir(parents=True)
    (out / "fixtures").mkdir()
    for name, v in fx.items():
        for kind in ("requests", "expected"):
            (out / "fixtures" / f"{name}-{kind}.hex").write_text("\n".join(v[kind]) + "\n")
            (out / "fixtures" / f"during-{name}-{kind}.hex").write_text(("\n".join(v[kind]) + "\n") * ms.DURING_REPEAT)
    manifests = {"d3-slot0": ["d3", None, None]} if args.early else {
        # H2: the shell's own slots, all host-driven
        "initial": ["d3", "d9", "loopback"],
        # H3: MicroBlossom in slot 2 (A72); the host keeps slots 0 and 1
        "with-mb": ["d3", "d9", None],
        # H4: slots 0 and 1 keep running while slot 2 is swapped
        # MicroBlossom -> loopback -> MicroBlossom (one long batch per swap)
        "swap-during": ["d3", "d9", None],
    }
    for name, cfg in manifests.items():
        (out / "fixtures" / f"{name}.tsv").write_text(manifest_rows(cfg, during=name.endswith("during")))
    files = {f"fixtures/{p.name}": sha(p) for p in sorted((out / "fixtures").iterdir())}

    info = mb["EXPECTED_INFO"]
    plan = {
        "schema": 1,
        "mode": "early" if args.early else "full",
        "a72_reads": {
            "shell_regs": [hex(A72_BASE + 8 * i) for i in range(13)],
            "slot_tlbs": [hex(A72_BASE + 0x100000 + r * 0x40000 + w) for r in range(3) for w in (0x0, 0x10000)],
            "poll": [hex(A72_BASE + 0x100000 + r * 0x40000 + 0x10000) for r in (1, 2)],
        },
        "board": {"bdf": "0000:81:00.0", "root_port": "0000:80:01.1", "foreign_bdfs": ["0000:e1:00.0"],
                  "fdev_name": "v80", "part_hint": "xcv80", **BOARDS[args.board]},
        "app": {"package": str(app) if app else None, "gate": app_gate},
        "shell": {"package": str(shell), "compatibility_id": compat, "gate": gate,
                  "pdi": str(boot_pdi), "pdi_sha256": sha(boot_pdi), "boot_image": str(boot)},
        "catalogue": catalogue,
        "coverage": {str(k): sorted(v) for k, v in sorted(covered.items())},
        "manifests": {k: f"fixtures/{k}.tsv" for k in manifests},
        "a72": {"bundle": str(bundle), "boot_tool": mb["BOOT"], "reference": mb["REFERENCE"],
                "mb_verify": str(MBHW / "mb-verify.sh"), "uart_cmd": str(MBHW / "uart_cmd.py"),
                "slot": MB_SLOT, "base": hex(A72_BASE + SLOT_USER(MB_SLOT)),
                "host_offset": hex(SLOT_USER(MB_SLOT)), "expected_info": info,
                "repeat": args.mb_repeat, "swap_repeat": args.mb_swap_repeat},
        "restore": {"shell": str(restore), "pdi": str(restore / "bitstreams/cyt_top.pdi"),
                    "pdi_sha256": sha(restore / "bitstreams/cyt_top.pdi"), "gate": restore_gate},
        "driver": {"ko": str(ko), "sha256": sha(ko), "name": "coyote_driver",
                   "vermagic": subprocess.run(["modinfo", "-F", "vermagic", str(ko)], capture_output=True,
                                              text=True).stdout.split()[0]},
        "tools": tools,
        "host_only_tools": host_only,
        "files": files,
        "scripts": {n: sha(HERE / n) for n in ("session_a72.sh", "vfpga_check_slot.py")},
        "helper_scripts": {str(MULTI / n): sha(MULTI / n) for n in ("timing_gate.py", "check_results.py")}
        | {str(MBHW / n): sha(MBHW / n) for n in ("mb-verify.sh", "uart_cmd.py", "mb-run")},
    }
    store = sorted({str(shell), str(boot), str(restore), str(driver), str(bundle), mb["BOOT"].rsplit("/bin/", 1)[0]} |
                   {c["package"] for c in catalogue} |
                   {str(Path(t).parents[1]) for k, t in tools.items() if k not in ("utils",) and k not in host_only} |
                   {str(Path(tools["utils"]).parent), str(Path(mb["REFERENCE"]).parents[1])})
    plan["copy_to_host"] = store
    (out / "plan.json").write_text(json.dumps(plan, indent=1) + "\n")
    print(json.dumps({"out": str(out), "gate": gate["gate"], "gate_reasons": gate.get("reasons"),
                      "gate_warnings": gate.get("warnings"), "coverage": plan["coverage"],
                      "a72_base": plan["a72"]["base"], "store_paths": len(store)}, indent=1))


if __name__ == "__main__":
    main()
