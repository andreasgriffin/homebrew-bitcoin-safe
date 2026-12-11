"""Forced main rebuilds must be reproducible and keep the stable formula untouched."""
import base64
from contextlib import redirect_stdout
import io
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from scripts import sync_release as sync


COMMIT = "a" * 40
URL = f"https://github.com/{sync.UPSTREAM}/archive/{COMMIT}.tar.gz"
CHECKSUM = "c" * 64
ROOT = Path(__file__).resolve().parents[1]


class ForceNightlyTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.nightly = Path(directory.name) / "bitcoin-safe-main.rb"
        self.stable = Path(directory.name) / "bitcoin-safe.rb"
        self.output = Path(directory.name) / "ci-output"
        recipe = (ROOT / "Formula/bitcoin-safe-main.rb").read_text()
        self.old = sync.rewrite_formula(recipe, "2.5.0-dev.0", URL, CHECKSUM, 2, 3)
        self.nightly.write_text(self.old)
        self.stable.write_text("unchanged stable\n")
        for mocked in (
            patch.object(sync, "NIGHTLY_FORMULA", self.nightly),
            patch.object(sync, "FORMULA", self.stable),
            patch.object(sync, "api", return_value={"sha": COMMIT}),
            patch.dict(os.environ, {"GITHUB_OUTPUT": str(self.output)}),
        ):
            mocked.start()
            self.addCleanup(mocked.stop)

    def test_force_rebuild_increments_revision_and_is_reproducible(self):
        with patch.object(sync, "archive_info", return_value=(CHECKSUM, "2.5.0")) as fetch:
            old, candidate = sync.sync_nightly(force=True)
            # Discovery and publication start from the same unchanged formula.
            self.assertEqual(sync.sync_nightly(force=True), (old, candidate))
        self.assertEqual(fetch.call_count, 2)
        fetch.assert_called_with(URL, read_version=True)
        self.assertEqual(old, self.old)
        self.assertEqual(candidate, self.old.replace("  revision 3\n", "  revision 4\n"))
        self.assertEqual(self.nightly.read_text(), self.old)

    def test_normal_sync_remains_noop(self):
        with patch.object(sync, "archive_info") as fetch:
            self.assertEqual(sync.sync_nightly(), (self.old, self.old))
        fetch.assert_not_called()

    def test_force_new_commit_uses_normal_version_rules(self):
        sync.api.return_value = {"sha": "b" * 40}
        for version, expected_revision, expected_epoch in (("2.5.0", 4, 2), ("2.5.1", 0, 3)):
            with self.subTest(version=version), patch.object(sync, "archive_info", return_value=(CHECKSUM, version)):
                _, normal = sync.sync_nightly()
                _, forced = sync.sync_nightly(force=True)
                self.assertEqual(forced, normal)
                self.assertEqual(sync.integer_field(forced, "revision"), expected_revision)
                self.assertEqual(sync.integer_field(forced, "version_scheme"), expected_epoch)

    def test_force_rejects_changed_pinned_archive(self):
        for checksum, version in (("d" * 64, "2.5.0"), (CHECKSUM, "2.5.1")):
            with self.subTest(checksum=checksum, version=version), \
                    patch.object(sync, "archive_info", return_value=(checksum, version)), \
                    self.assertRaisesRegex(ValueError, "Pinned main archive"):
                sync.sync_nightly(force=True)
        self.assertEqual(self.nightly.read_text(), self.old)
        self.assertFalse(self.output.exists())

    def test_force_cli_emits_candidate_without_touching_stable(self):
        with patch.object(sync, "archive_info", return_value=(CHECKSUM, "2.5.0")), \
                patch("sys.argv", ["sync_release.py", "--nightly", "--force"]), redirect_stdout(io.StringIO()):
            sync.main()
        outputs = dict(line.split("=", 1) for line in self.output.read_text().splitlines())
        self.assertEqual(outputs["changed"], "true")
        self.assertEqual(base64.b64decode(outputs["formula"]).decode(), self.nightly.read_text())
        self.assertEqual(sync.integer_field(self.nightly.read_text(), "revision"), 4)
        self.assertEqual(self.stable.read_text(), "unchanged stable\n")

    def test_force_dry_run_does_not_write(self):
        with patch.object(sync, "archive_info", return_value=(CHECKSUM, "2.5.0")), \
                patch("sys.argv", ["sync_release.py", "--nightly", "--force", "--dry-run"]), redirect_stdout(io.StringIO()) as result:
            sync.main()
        self.assertIn("+  revision 4", result.getvalue())
        self.assertEqual(self.nightly.read_text(), self.old)
        self.assertFalse(self.output.exists())

    def test_force_requires_nightly(self):
        for args in (["--force"], ["--commit", COMMIT, "--force"]):
            with self.subTest(args=args), patch("sys.argv", ["sync_release.py", *args]), \
                    patch("sys.stderr", new=io.StringIO()), self.assertRaises(SystemExit) as error:
                sync.main()
            self.assertEqual(error.exception.code, 2)
        sync.api.assert_not_called()


if __name__ == "__main__":
    unittest.main()
