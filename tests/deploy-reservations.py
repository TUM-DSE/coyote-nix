"""Isolated deploy-hw and claim reservation command-boundary regressions. No device access.

The fake fpgahog models reservation acquire/release/verify: a claim the caller
already holds is reused ("Reusing ..."), a token release removes only the claim
created with that token.
"""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(sys.argv.pop(1)).resolve()
TOKEN = "12345678-1234-1234-1234-123456789abc"


class Reservations(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(self.tmp.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.events = self.root / "events"
        self.state = self.root / "state"
        self.state.write_text("{}")
        self.image = self.root / "image.pdi"
        self.image.touch()
        (self.root / "driver.ko").touch()
        self.env = dict(
            os.environ,
            PATH=f"{self.bin}:{os.environ['PATH']}",
            FIXTURE=str(self.root),
            FPGA_BDF="0000:81:00.0",
        )
        for key in (
            "COYOTE_NIX_BOARD",
            "COYOTE_DRIVER_KO",
            "COYOTE_NIX_FACTS_REPORTED",
        ):
            self.env.pop(key, None)
        self.script(
            "sudo",
            'if [ "$1" = -v ]; then exit 0; fi; if [ "$1" = -n ]; then shift; fi; exec "$@"',
        )
        self.script("uuidgen", f"echo {TOKEN}")
        for command in (
            "unload-driver",
            "hot-reset",
            "program-cli",
            "set-hugepages",
            "insert-driver",
        ):
            self.script(
                command,
                f'if [ "${{1:-}}" = --dry-run ]; then exit 0; fi; echo {command} >> "$FIXTURE/events"; if [ "${{SIGNAL_STEP:-}}" = {command} ]; then kill -TERM "$DEPLOY_PID"; fi; if [ "${{FAIL_STEP:-}}" = {command} ]; then exit 23; fi',
            )
        self.script(
            "fpgahog",
            '''exec "'''
            + sys.executable
            + """" - "$@" <<'PY'
import os, sys, json
from pathlib import Path
root=Path(os.environ['FIXTURE']); path=root/'state'
a=sys.argv[1:]; state=json.loads(path.read_text())
if a[0]=='status':
    holder=state.get('owner','free')
    print('FPGAs:')
    print('Resource  PCI address   Driver  Claim  Enforcement')
    print(f'v80       0000:81:00.0  -       {holder}   unlocked')
    print('u280      0000:e1:00.0  -       free   unlocked')
    print()
    print('Active claims:')
    print('Remaining                  User   Resources  Comment')
    if state:
        comment='deploy-hw reservation '+state['token'] if 'token' in state else 'running tests'
        print(f"until explicitly released  {state['owner']:<5}  v80        (exclusive) {comment}")
    sys.exit(0)
action=a[1]
with (root/'events').open('a') as f: f.write('hog '+action+'\\n')
if action in ('acquire','verify'):
    assert a[a.index('--bdf')+1]=='0000:81:00.0'
if action=='acquire':
    # Like fpgahog, report maintenance first.
    print('Maintenance: 0 claims expired, 0 hogs released')
    expiry=a[a.index('--expiry')+1]
    if expiry not in ('never','4h'):
        print('invalid expiry',file=sys.stderr); sys.exit(2)
    if state.get('owner')=='alice':
        print('v80 is reserved by alice (never); refusing deployment',file=sys.stderr); sys.exit(1)
    if state:
        print("Reusing reservation 1 for v80 (expiry unchanged). Release: sudo fpgahog release 'v80'")
    else:
        token=a[a.index('--token')+1]
        state={'owner':'me','token':token, 'expiry':expiry}
        print('Reserved v80 (claim 1). Release: sudo fpgahog reservation release --token '+token)
elif action=='release':
    if os.environ.get('CLEANUP_FAIL'): sys.exit(9)
    if state.get('token')==a[a.index('--token')+1]: state={}
    print('reservation rollback complete (pre-existing claims preserved)')
elif action=='verify':
    if os.environ.get('VERIFY_FAIL'): sys.exit(8)
    assert state.get('owner')=='me'
else: raise AssertionError(action)
path.write_text(json.dumps(state))
PY""",
        )
        common = (ROOT / "nix/tools/coyote-common.sh").read_text()
        preamble = (
            common
            + """export DEPLOY_PID=$$
resolve_project_root() { echo "$FIXTURE"; }
resolve_target_platform() { echo versal; }
resolve_driver_package_name() { echo fixture; }
resolve_default_driver_ko_from_package() { echo "$FIXTURE/driver.ko"; }
coyote_driver_preflight() { requested_module=coyote_driver_versal; }
coyote_unload_preflight() { current_module=""; }
coyote_record_other_fpgas() { :; }
coyote_post_rescan_check() { :; }
coyote_check_other_fpgas() { :; }
"""
        )
        self.script("deploy", preamble + (ROOT / "nix/tools/deploy-hw.sh").read_text())
        self.script("claim", common + (ROOT / "nix/tools/claim.sh").read_text())

    def script(self, name, body):
        path = self.bin / name
        path.write_text(f"#!{shutil.which('bash')}\nset -euo pipefail\n" + body + "\n")
        path.chmod(0o755)

    def run_deploy(self, *args):
        return subprocess.run(
            [str(self.bin / "deploy"), *args, str(self.image)],
            env=self.env,
            text=True,
            capture_output=True,
            timeout=15,
        )

    def run_claim(self, *args):
        return subprocess.run(
            [str(self.bin / "claim"), *args],
            env=self.env,
            text=True,
            capture_output=True,
            timeout=15,
        )

    def log(self):
        return self.events.read_text().splitlines() if self.events.exists() else []

    def held(self):
        return json.loads(self.state.read_text())

    def test_no_claim_leaves_fpgahog_alone(self):
        r = self.run_deploy("--no-claim")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertFalse(any(x.startswith("hog") for x in self.log()))

    def test_unclaimed_fpga_is_claimed_and_kept_on_success(self):
        r = self.run_deploy()
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(
            self.held(), {"owner": "me", "token": TOKEN, "expiry": "never"}
        )
        self.assertEqual(self.log()[0], "hog acquire")
        self.assertEqual(self.log()[-1], "hog verify")
        self.assertIn("Release:", r.stdout)

    def test_release_on_success_releases_only_a_new_claim(self):
        r = self.run_deploy("--release")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.held(), {})
        self.assertEqual(self.log()[-2:], ["hog verify", "hog release"])
        self.state.write_text('{"owner":"me","token":"from-claim"}')
        r = self.run_deploy("--release")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.held()["token"], "from-claim")
        self.assertIn("did not create it", r.stdout)

    def test_explicit_expiry(self):
        for args in (("--hog=4h",), ("--claim-expiry", "4h"), ("--claim-expiry=4h",)):
            with self.subTest(args=args):
                self.state.write_text("{}")
                r = self.run_deploy(*args)
                self.assertEqual(r.returncode, 0, r.stderr)
                self.assertEqual(self.held()["expiry"], "4h")

    def test_conflict_prints_owner_before_hardware(self):
        self.state.write_text('{"owner":"alice"}')
        r = self.run_deploy()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("alice", r.stderr)
        self.assertTrue(all(x.startswith("hog") for x in self.log()))
        self.assertEqual(self.held()["owner"], "alice")

    def test_each_deployment_failure_releases_new_claim(self):
        for step in (
            "unload-driver",
            "hot-reset",
            "program-cli",
            "set-hugepages",
            "insert-driver",
        ):
            with self.subTest(step=step):
                self.env["FAIL_STEP"] = step
                r = self.run_deploy()
                self.assertEqual(r.returncode, 23, r.stderr)
                self.assertEqual(self.held(), {})

    def test_termination_releases_new_claim(self):
        self.env["SIGNAL_STEP"] = "program-cli"
        r = self.run_deploy()
        self.assertEqual(r.returncode, 143, r.stderr)
        self.assertEqual(self.held(), {})

    def test_failed_enforcement_verification_rolls_back(self):
        self.env["VERIFY_FAIL"] = "1"
        r = self.run_deploy()
        self.assertEqual(r.returncode, 8, r.stderr)
        self.assertEqual(self.held(), {})

    def test_failure_leaves_an_existing_claim_alone(self):
        self.state.write_text('{"owner":"me","token":"existing"}')
        self.env["FAIL_STEP"] = "program-cli"
        r = self.run_deploy()
        self.assertEqual(r.returncode, 23, r.stderr)
        self.assertEqual(self.held()["token"], "existing")
        self.assertNotIn("hog release", self.log())
        self.assertIn("leaves it alone", r.stdout)

    def test_cleanup_failure_reports_recovery_and_preserves_error(self):
        self.env.update(FAIL_STEP="program-cli", CLEANUP_FAIL="1")
        r = self.run_deploy()
        self.assertEqual(r.returncode, 23, r.stderr)
        self.assertIn("releasing the claim failed", r.stderr)
        self.assertIn("reservation release --token", r.stderr)

    def test_invalid_expiry_never_touches_hardware(self):
        for args in (("--hog=",), ("--hog=bogus",), ("--claim-expiry",)):
            r = self.run_deploy(*args)
            self.assertNotEqual(r.returncode, 0)
            self.assertTrue(all(x.startswith("hog") for x in self.log()))
            self.assertEqual(self.held(), {})

    def test_missing_fpgahog_fails_before_hardware(self):
        (self.bin / "fpgahog").unlink()
        self.env["PATH"] = ":".join(
            d
            for d in self.env["PATH"].split(":")
            if not os.access(os.path.join(d, "fpgahog"), os.X_OK)
        )
        r = self.run_deploy()
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("--no-claim", r.stderr)
        self.assertEqual(self.log(), [])

    def test_dry_run_shows_the_claim_and_takes_none(self):
        r = self.run_deploy("--dry-run")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn(
            "would run: sudo fpgahog reservation acquire --bdf 0000:81:00.0", r.stdout
        )
        self.assertEqual(self.log(), [])

    def test_claim_then_deploys_reuse_it_and_release_with_its_token(self):
        r = self.run_claim("--bdf", "81:00.0")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), TOKEN)
        self.assertIn("claim --release --token " + TOKEN, r.stderr)
        for args in ((), ("--release",)):
            self.env["FAIL_STEP"] = "program-cli"
            self.assertEqual(self.run_deploy(*args).returncode, 23)
            self.env.pop("FAIL_STEP")
            self.assertEqual(self.run_deploy(*args).returncode, 0)
            self.assertEqual(self.held()["token"], TOKEN)
        r = self.run_claim("--bdf", "81:00.0")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout, "")
        self.assertIn("already hold", r.stderr)
        r = self.run_claim("--release", "--token", TOKEN)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.held(), {})

    def test_claim_conflict_and_dry_run(self):
        r = self.run_claim("--bdf", "81:00.0", "--dry-run")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("would run: sudo fpgahog reservation acquire", r.stdout)
        self.assertEqual(self.log(), [])
        self.state.write_text('{"owner":"alice"}')
        r = self.run_claim("--bdf", "81:00.0")
        self.assertNotEqual(r.returncode, 0)
        self.assertIn("alice", r.stderr)
        self.assertEqual(r.stdout, "")
        self.assertEqual(self.held()["owner"], "alice")
        r = self.run_claim("--release")
        self.assertNotEqual(r.returncode, 0)

    def test_claim_status_and_release_subcommand(self):
        r = self.run_claim("status", "--bdf", "81:00.0")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(
            r.stdout.splitlines(),
            ["alias=v80", "bdf=0000:81:00.0", "holder=free", "token="],
        )
        token = self.run_claim("--bdf", "81:00.0").stdout.strip()
        r = self.run_claim("status", "--bdf", "81:00.0")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.splitlines()[2:], ["holder=me", "token=" + token])
        self.state.write_text('{"owner":"alice"}')
        r = self.run_claim("status", "--bdf", "81:00.0")
        self.assertEqual(r.stdout.splitlines()[2:], ["holder=alice", "token="])
        self.state.write_text(json.dumps({"owner": "me", "token": token}))
        r = self.run_claim("release", "--token", token)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.held(), {})

    def test_no_driver_keeps_the_claim_without_verifying_it(self):
        r = self.run_deploy("--no-driver")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertNotIn("insert-driver", self.log())
        self.assertNotIn("hog verify", self.log())
        self.assertEqual(self.held()["token"], TOKEN)
        self.assertIn("reservation verify --bdf 0000:81:00.0", r.stdout)


if __name__ == "__main__":
    unittest.main()
