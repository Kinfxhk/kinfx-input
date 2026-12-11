#!/usr/bin/env python3
"""Run normalize-enabled-sources.sh against fake `defaults` and `plutil`.

The script is the one postinstall runs. These cases are the preference-list
shapes from the duplicate-registration report, plus a second run that must
not write again.
"""

import os
import plistlib
import subprocess
import tempfile
import textwrap
import unittest
from pathlib import Path

HERE = Path(__file__).resolve().parent
MAC = HERE.parents[1]
SCRIPT = MAC / "Resources/pkg-scripts/normalize-enabled-sources.sh"
ID = "hk.kinfx.inputmethod.KINFXInput"
MODE = ID + ".Hant"
THIRD = "com.apple.inputsources"
THIRD_KEY = "AppleEnabledThirdPartyInputSources"
HI = "com.apple.HIToolbox"
HI_KEY = "AppleEnabledInputSources"


def parent():
    return {"Bundle ID": ID, "InputSourceKind": "Keyboard Input Method"}


def mode():
    return {"Bundle ID": ID, "Input Mode": MODE, "InputSourceKind": "Input Mode"}


def layout(name="U.S.", layout_id=0):
    return {
        "InputSourceKind": "Keyboard Layout",
        "KeyboardLayout ID": layout_id,
        "KeyboardLayout Name": name,
    }


def ours(entries):
    return [entry for entry in entries or [] if entry.get("Bundle ID") == ID or entry.get("Input Mode") == MODE]


class NormalizeScriptTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        root = Path(self.tmp.name)
        self.store = root / "store"
        self.log = root / "log"
        bindir = root / "bin"
        bindir.mkdir()
        for name, target in (("defaults", "mock-defaults.py"), ("plutil", "mock-plutil.py")):
            wrapper = bindir / name
            wrapper.write_text(
                "#!/bin/sh\nexec python3 '%s' \"$@\"\n" % (HERE / target),
                encoding="utf-8",
            )
            wrapper.chmod(0o755)
        self.env = os.environ.copy()
        self.env["PATH"] = str(bindir) + os.pathsep + self.env.get("PATH", "")
        self.env["KINFX_JS_RUNNER"] = "node"
        self.env["KINFX_DEFAULTS_STORE"] = str(self.store)
        self.env["KINFX_DEFAULTS_LOG"] = str(self.log)
        self.env.pop("KINFX_OS_MAJOR", None)

    def write_domain(self, scope, domain, data):
        path = self.store / scope / (domain + ".plist")
        path.parent.mkdir(parents=True, exist_ok=True)
        with path.open("wb") as handle:
            plistlib.dump(data, handle, fmt=plistlib.FMT_XML)

    def read_domain(self, scope, domain):
        path = self.store / scope / (domain + ".plist")
        if not path.exists():
            return None
        with path.open("rb") as handle:
            return plistlib.load(handle)

    def run_normalize(self, major):
        env = dict(self.env)
        env["KINFX_OS_MAJOR"] = str(major)
        result = subprocess.run(
            ["bash", str(SCRIPT), ID, MODE],
            env=env,
            check=False,
            text=True,
            capture_output=True,
        )
        if result.returncode != 0:
            self.fail(textwrap.dedent(
                """
                normalize-enabled-sources.sh exited %s
                stdout:
                %s
                stderr:
                %s
                """
            ) % (result.returncode, result.stdout, result.stderr))
        return result

    def log_text(self):
        if not self.log.exists():
            return ""
        return self.log.read_text(encoding="utf-8")

    def clear_log(self):
        if self.log.exists():
            self.log.write_text("", encoding="utf-8")

    def test_fresh_macos_26_creates_one_third_party_pair(self):
        self.run_normalize(26)
        third = self.read_domain("any", THIRD)
        self.assertEqual(third[THIRD_KEY], [parent(), mode()])
        self.assertIsNone(self.read_domain("any", HI))
        self.assertIsNone(self.read_domain("host", THIRD))
        self.clear_log()
        self.run_normalize(26)
        self.assertEqual(self.log_text(), "")
        self.assertEqual(self.read_domain("any", THIRD)[THIRD_KEY], [parent(), mode()])

    def test_fresh_macos_13_creates_one_hitoolbox_pair(self):
        self.run_normalize(13)
        hi = self.read_domain("any", HI)
        self.assertEqual(hi[HI_KEY], [parent(), mode()])
        self.assertIsNone(self.read_domain("any", THIRD))

    def test_healthy_reinstall_does_not_add_hitoolbox(self):
        self.write_domain("any", THIRD, {THIRD_KEY: [parent(), mode()]})
        self.write_domain("any", HI, {HI_KEY: [layout()], "Marker": "keep"})
        before = (self.store / "any" / (HI + ".plist")).read_bytes()
        self.run_normalize(26)
        self.assertEqual(self.log_text(), "")
        self.assertEqual((self.store / "any" / (HI + ".plist")).read_bytes(), before)
        self.assertEqual(self.read_domain("any", THIRD)[THIRD_KEY], [parent(), mode()])

    def test_m5_duplicates_collapse_and_special_characters_survive(self):
        fancy = layout('A & B < C "D"\nline', 252)
        near = {"Bundle ID": ID + "Extra", "InputSourceKind": "Keyboard Input Method"}
        self.write_domain("any", THIRD, {
            THIRD_KEY: [layout(), parent(), near, parent(), mode()],
            "Marker": "keep-third",
        })
        self.write_domain("any", HI, {
            HI_KEY: [fancy, parent(), mode()],
            "Marker": "keep-hi",
        })
        self.run_normalize(26)
        third = self.read_domain("any", THIRD)
        hi = self.read_domain("any", HI)
        self.assertEqual(third["Marker"], "keep-third")
        self.assertEqual(hi["Marker"], "keep-hi")
        self.assertEqual(third[THIRD_KEY], [layout(), parent(), mode(), near])
        self.assertEqual(hi[HI_KEY], [fancy])
        self.assertEqual(len(ours(third[THIRD_KEY])), 2)
        self.assertEqual(ours(hi[HI_KEY]), [])
        self.clear_log()
        self.run_normalize(26)
        self.assertEqual(self.log_text(), "")

    def test_upgrade_from_hitoolbox_only(self):
        self.write_domain("any", HI, {HI_KEY: [layout(), parent(), mode(), parent()]})
        self.run_normalize(26)
        self.assertEqual(self.read_domain("any", THIRD)[THIRD_KEY], [parent(), mode()])
        self.assertEqual(self.read_domain("any", HI)[HI_KEY], [layout()])

    def test_distinct_host_copy_is_stripped(self):
        self.write_domain("any", THIRD, {THIRD_KEY: [layout(), parent(), mode()]})
        self.write_domain("any", HI, {HI_KEY: [layout(), parent()]})
        self.write_domain("host", THIRD, {THIRD_KEY: [parent(), mode(), mode()]})
        self.write_domain("host", HI, {HI_KEY: [parent(), layout("ABC", 1)], "Marker": "host"})
        self.run_normalize(26)
        self.assertEqual(ours(self.read_domain("any", THIRD)[THIRD_KEY]), [parent(), mode()])
        self.assertEqual(ours(self.read_domain("any", HI)[HI_KEY]), [])
        self.assertEqual(ours(self.read_domain("host", THIRD)[THIRD_KEY]), [])
        host_hi = self.read_domain("host", HI)
        self.assertEqual(host_hi[HI_KEY], [layout("ABC", 1)])
        self.assertEqual(host_hi["Marker"], "host")

    def test_identical_host_snapshot_is_not_erased_on_the_first_run(self):
        dirty_third = [parent(), parent(), mode()]
        dirty_hi = [layout(), parent(), mode()]
        self.write_domain("any", THIRD, {THIRD_KEY: dirty_third})
        self.write_domain("any", HI, {HI_KEY: list(dirty_hi)})
        self.write_domain("host", THIRD, {THIRD_KEY: list(dirty_third)})
        self.write_domain("host", HI, {HI_KEY: list(dirty_hi)})
        host_before = (self.store / "host" / (THIRD + ".plist")).read_bytes()
        self.run_normalize(26)
        self.assertEqual((self.store / "host" / (THIRD + ".plist")).read_bytes(), host_before)
        self.assertEqual(ours(self.read_domain("any", THIRD)[THIRD_KEY]), [parent(), mode()])
        self.run_normalize(26)
        self.assertEqual(ours(self.read_domain("any", THIRD)[THIRD_KEY]), [parent(), mode()])
        self.assertEqual(ours(self.read_domain("host", THIRD)[THIRD_KEY]), [])
        self.assertEqual(ours(self.read_domain("host", HI)[HI_KEY]), [])
        self.clear_log()
        self.run_normalize(26)
        self.assertEqual(self.log_text(), "")


if __name__ == "__main__":
    unittest.main()
