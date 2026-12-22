#!/usr/bin/env python3
"""Hardware safety gate for a Coyote/QShell shell package (not a build check).

Before the Coyote driver is inserted, the 333 MHz static clock must be clean:
the static->shell control path on that clock caused host crashes at driver
probe (4n8ny6, WNS -1.855 ns). The gate reads the shell package's own
routed `report_timing_summary` output, after checking its SHA-256 against the
package's metadata/artifacts.json, and requires:

  * clock with period 3.003 ns (clkout1_primitive): setup WNS >= 0 and
    0 failing setup endpoints, hold WHS >= 0 and 0 failing hold endpoints;
  * design-wide hold WHS >= 0 and 0 failing hold endpoints;
  * inter-clock 333<->250 setup WNS >= 0 (asynchronous crossings).

250 MHz (QShell/decoder) setup failures are allowed and only reported.
Exit status: 0 pass, 1 rejected, 2 report missing/malformed.
"""
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

STATIC_PERIOD = 3.003
SHELL_PERIOD = 4.000
NUM = r"-?\d+(?:\.\d+)?"


def fail(msg):
    print(json.dumps({"gate": "malformed", "error": msg}))
    sys.exit(2)


def section(text, title):
    m = re.search(r"\| " + re.escape(title) + r"\n\| -+\n-+\n(.*?)(?=\n-{20,}\n\| )", text, re.S)
    if not m:
        fail(f"section '{title}' not found")
    return m.group(1)


def numeric_row(line):
    tokens = line.split()
    nums = []
    for t in tokens[::-1]:
        if re.fullmatch(NUM, t):
            nums.append(float(t))
        else:
            break
    return tokens[0], nums[::-1]


def parse(report):
    text = report.read_text()
    if "Design State      : Routed" not in text:
        fail("report is not from a routed design")
    periods = {}
    for line in section(text, "Clock Summary").splitlines():
        m = re.match(r"\s*(\S+)\s+\{[^}]*\}\s+(" + NUM + r")\s+(" + NUM + r")", line)
        if m:
            periods[m.group(1)] = float(m.group(2))
    design = section(text, "Design Timing Summary")
    dl = [l for l in design.splitlines() if re.match(r"\s*" + NUM + r"\s", l)]
    if len(dl) != 1:
        fail("design timing summary row not found")
    d = [float(x) for x in dl[0].split()]
    result = {"design": {"wns": d[0], "tns": d[1], "setup_failing": int(d[2]), "setup_total": int(d[3]),
                         "whs": d[4], "ths": d[5], "hold_failing": int(d[6]), "hold_total": int(d[7])},
              "clocks": {}, "inter": []}
    for line in section(text, "Intra Clock Table").splitlines():
        if not line.strip() or line.strip().startswith(("Clock", "-----")):
            continue
        name, nums = numeric_row(line)
        if len(nums) == 12:  # setup, hold and pulse-width columns all present
            result["clocks"][name] = {"period": periods.get(name), "wns": nums[0], "tns": nums[1],
                                      "setup_failing": int(nums[2]), "setup_total": int(nums[3]),
                                      "whs": nums[4], "ths": nums[5], "hold_failing": int(nums[6]),
                                      "hold_total": int(nums[7])}
    for line in section(text, "Inter Clock Table").splitlines():
        tokens = line.split()
        if len(tokens) >= 6 and not line.strip().startswith(("From", "-----")):
            nums = [float(t) for t in tokens[2:] if re.fullmatch(NUM, t)]
            entry = {"from": tokens[0], "to": tokens[1], "wns": nums[0], "tns": nums[1],
                     "setup_failing": int(nums[2]), "setup_total": int(nums[3])}
            if len(nums) >= 8:
                entry.update(whs=nums[4], hold_failing=int(nums[6]))
            result["inter"].append(entry)
    return result


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("shell_package", type=Path)
    ap.add_argument("--config", default="0")
    ap.add_argument("--json", type=Path, help="also write the result here")
    args = ap.parse_args()
    pkg = args.shell_package.resolve()
    rel = f"reports/config_{args.config}/shell_timing_summary_c{args.config}.rpt"
    report = pkg / rel
    if not report.is_file():
        fail(f"{rel} missing in {pkg}")
    artifacts = {a["path"]: a["sha256"] for a in json.loads((pkg / "metadata/artifacts.json").read_text())}
    digest = hashlib.sha256(report.read_bytes()).hexdigest()
    if artifacts.get(rel) != digest:
        fail(f"{rel} sha256 {digest} does not match metadata/artifacts.json {artifacts.get(rel)}")
    t = parse(report)
    static = [n for n, c in t["clocks"].items() if c["period"] is not None and abs(c["period"] - STATIC_PERIOD) < 1e-3]
    shell = [n for n, c in t["clocks"].items() if c["period"] is not None and abs(c["period"] - SHELL_PERIOD) < 1e-3]
    if len(static) != 1 or len(shell) != 1:
        fail(f"expected one 333 MHz and one 250 MHz clock with timed paths, got {static} / {shell}")
    s, w = t["clocks"][static[0]], t["clocks"][shell[0]]
    reasons = []
    if s["wns"] < 0 or s["setup_failing"] != 0:
        reasons.append(f"333 MHz {static[0]} setup WNS {s['wns']} ns, {s['setup_failing']} failing endpoints")
    if s["whs"] < 0 or s["hold_failing"] != 0:
        reasons.append(f"333 MHz {static[0]} hold WHS {s['whs']} ns, {s['hold_failing']} failing endpoints")
    if t["design"]["whs"] < 0 or t["design"]["hold_failing"] != 0:
        reasons.append(f"design hold WHS {t['design']['whs']} ns, {t['design']['hold_failing']} failing endpoints")
    for e in t["inter"]:
        if {e["from"], e["to"]} == {static[0], shell[0]} and (e["wns"] < 0 or e["setup_failing"]):
            reasons.append(f"crossing {e['from']}->{e['to']} WNS {e['wns']} ns, {e['setup_failing']} failing")
    warnings = []
    if w["wns"] < 0 or w["setup_failing"]:
        warnings.append(f"250 MHz {shell[0]} setup WNS {w['wns']} ns, {w['setup_failing']} failing endpoints "
                        "(allowed; flag wrong data as possibly timing-related)")
    out = {"gate": "pass" if not reasons else "reject", "shell_package": str(pkg), "report": rel,
           "report_sha256": digest, "static_clock": static[0], "shell_clock": shell[0],
           "static": s, "shell": w, "design": t["design"], "inter": t["inter"],
           "reasons": reasons, "warnings": warnings}
    text = json.dumps(out, indent=1)
    print(text)
    if args.json:
        args.json.write_text(text + "\n")
    sys.exit(0 if not reasons else 1)


if __name__ == "__main__":
    main()
