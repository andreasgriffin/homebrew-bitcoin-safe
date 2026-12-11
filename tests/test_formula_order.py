"""Keep release-generated metadata in Homebrew's required component order."""
from pathlib import Path
import re
import unittest

from scripts.sync_release import field, integer_field, rewrite_formula, update_formula, update_manual_formula


ROOT = Path(__file__).resolve().parents[1]


class FormulaOrderTests(unittest.TestCase):
    def assert_metadata_order(self, formula, expected):
        fields = re.findall(r'^  (url|version|sha256|license|revision|version_scheme) ', formula, re.M)
        self.assertEqual(fields, expected)

    def test_checked_in_and_rewritten_formulas(self):
        for name in ("bitcoin-safe.rb", "bitcoin-safe-main.rb"):
            old = (ROOT / "Formula" / name).read_text()
            with self.subTest(formula=name):
                expected = ["url", "version", "sha256", "license"]
                if integer_field(old, "revision"):
                    expected.append("revision")
                if integer_field(old, "version_scheme"):
                    expected.append("version_scheme")
                self.assert_metadata_order(old, expected)

                rewritten = rewrite_formula(old, "2.6.0", "new-url", "new-hash", 3, 2)
                self.assert_metadata_order(rewritten, ["url", "version", "sha256", "license", "revision", "version_scheme"])
                self.assertEqual(integer_field(rewritten, "revision"), 2)
                self.assertEqual(integer_field(rewritten, "version_scheme"), 3)

                reset = rewrite_formula(rewritten, "2.6.1", "next-url", "next-hash", 3)
                self.assert_metadata_order(reset, ["url", "version", "sha256", "license", "version_scheme"])
                self.assertEqual(integer_field(reset, "revision"), 0)

                cleared = rewrite_formula(reset, "2.6.2", "last-url", "last-hash", 0)
                self.assert_metadata_order(cleared, ["url", "version", "sha256", "license"])

    def test_stable_rollback_and_nightly_revision(self):
        stable = (ROOT / "Formula/bitcoin-safe.rb").read_text()
        stable = rewrite_formula(stable, "2.6.0", "old-url", "old-hash", 2)
        rollback = update_formula(stable, "2.5.0", "new-url", "new-hash")
        self.assert_metadata_order(rollback, ["url", "version", "sha256", "license", "version_scheme"])
        self.assertEqual(integer_field(rollback, "version_scheme"), 3)

        nightly = (ROOT / "Formula/bitcoin-safe-main.rb").read_text()
        new = update_manual_formula(nightly, field(nightly, "version"), "new-url", "new-hash")
        self.assert_metadata_order(new, ["url", "version", "sha256", "license", "revision", "version_scheme"] if integer_field(nightly, "version_scheme") else ["url", "version", "sha256", "license", "revision"])
        self.assertEqual(integer_field(new, "revision"), integer_field(nightly, "revision") + 1)

    def test_rewrite_without_license(self):
        old = 'class Test < Formula\n  url "old"\n  version "2.5.0"\n  sha256 "oldhash"\nend\n'
        rewritten = rewrite_formula(old, "2.5.1", "new", "newhash", 3, 2)
        self.assert_metadata_order(rewritten, ["url", "version", "sha256", "revision", "version_scheme"])
