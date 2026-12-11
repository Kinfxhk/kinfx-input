#!/usr/bin/env python3
"""The input-source name macOS shows is not CFBundleDisplayName alone.

kTISPropertyLocalizedName for an input mode is CFBundleCopyLocalizedString
with the mode id as the key. A missing key comes back as the id itself.
CFBundleDisplayName is the subtitle under that title. These files have to
agree, and build.sh has to copy the .lproj folders into the bundle.
"""

import plistlib
import re
import unittest
from pathlib import Path

MAC = Path(__file__).resolve().parents[2]
NAME = "KINFX 速成中英混打"
BUNDLE = "hk.kinfx.inputmethod.KINFXInput"
MODE = BUNDLE + ".Hant"
LOCALES = ["zh-Hant", "zh-Hant-HK", "zh_TW", "zh_HK", "zh-Hans", "en", "Base"]
KEYS = ["CFBundleName", "CFBundleDisplayName", BUNDLE, MODE]
COMMENT = re.compile(r"/\*.*?\*/", re.S)
PAIR = re.compile(r'"((?:\\.|[^"\\])*)"\s*=\s*"((?:\\.|[^"\\])*)"\s*;')


def parse_strings(text):
    text = COMMENT.sub("", text)
    return {match.group(1): match.group(2) for match in PAIR.finditer(text)}


class InputSourceNameTest(unittest.TestCase):
    def test_plist_name_and_ids(self):
        with (MAC / "Resources/Info.plist").open("rb") as handle:
            info = plistlib.load(handle)
        self.assertEqual(info["CFBundleIdentifier"], BUNDLE)
        self.assertEqual(info["TISInputSourceID"], BUNDLE)
        self.assertEqual(info["CFBundleName"], NAME)
        self.assertEqual(info["CFBundleDisplayName"], NAME)
        self.assertEqual(info["CFBundleDevelopmentRegion"], "zh_TW")
        modes = info["ComponentInputModeDict"]["tsInputModeListKey"]
        self.assertEqual(list(modes), [MODE])
        self.assertEqual(modes[MODE]["TISInputSourceID"], MODE)
        self.assertIs(modes[MODE]["tsInputModeDefaultStateKey"], True)
        self.assertEqual(modes[MODE]["tsInputModeMenuIconFileKey"], "KINFX.tiff")
        for locale in LOCALES:
            if locale == "Base":
                continue
            self.assertIn(locale, info["CFBundleLocalizations"])

    def test_every_locale_resolves_the_mode_id(self):
        canonical = None
        for locale in LOCALES:
            path = MAC / "Resources" / (locale + ".lproj") / "InfoPlist.strings"
            text = path.read_text(encoding="utf-8")
            self.assertNotIn("\ufeff", text)
            parsed = parse_strings(text)
            self.assertEqual(list(parsed), KEYS)
            for key in KEYS:
                self.assertEqual(parsed[key], NAME)
            if canonical is None:
                canonical = text
            else:
                self.assertEqual(text, canonical)

    def test_build_copies_lproj_before_signing(self):
        text = (MAC / "build.sh").read_text(encoding="utf-8")
        copy_at = text.find("Resources/*.lproj")
        sign_at = text.find('codesign "${OPTS[@]}" --entitlements')
        self.assertGreater(copy_at, 0)
        self.assertLess(copy_at, sign_at)
        self.assertIn('"$APP/Contents/Resources/"', text)

    def test_installers_call_the_normalizer_once(self):
        post = (MAC / "Resources/pkg-scripts/postinstall").read_text(encoding="utf-8")
        dev = (MAC / "install-dev.sh").read_text(encoding="utf-8")
        for text in (post, dev):
            self.assertIn("normalize-enabled-sources.sh", text)
            self.assertNotIn("array-add", text)
        register_at = post.find('"$BIN" --register')
        normalize_at = post.find("normalize-enabled-sources.sh")
        refresh_at = post.find("killall TextInputMenuAgent")
        self.assertGreater(register_at, 0)
        self.assertLess(register_at, normalize_at)
        self.assertLess(normalize_at, refresh_at)
        self.assertIn("lsregister", post)
        self.assertIn('[[ "$p" == "$APP" ]] && continue', post)


if __name__ == "__main__":
    unittest.main()
