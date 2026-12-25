"""Exercise the formula's Python checks without needing a macOS host."""
from pathlib import Path
import contextlib
import hashlib
import re
import sys
import tempfile
import textwrap
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]
FORMULA = (ROOT / "Formula/bitcoin-safe.rb").read_text()
PREFLIGHT, BOOTSTRAP, SMOKE = [
    textwrap.dedent(code)
    for code in re.findall(r"<<~PYTHON\n(.*?)^    PYTHON$", FORMULA, re.M | re.S)
]


class RuntimeTests(unittest.TestCase):
    def test_missing_expat_stops_before_venv(self):
        self.assertLess(FORMULA.index("import pyexpat"), FORMULA.index('"venv", tools'))
        with patch.dict("sys.modules", {"pyexpat": None}):
            with self.assertRaisesRegex(SystemExit, "pyexpat.*DMG"):
                exec(PREFLIGHT)

    @unittest.skipIf(sys.version_info < (3, 11), "bootstrap uses tomllib")
    def test_bootstrap_rejects_unlocked_wheel_before_install(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            digest = hashlib.sha256(b"expected").hexdigest()
            (root / "poetry.lock").write_text(
                '[[package]]\nname = "poetry"\nversion = "1"\ngroups = ["dev"]\n'
                f'files = [{{ hash = "sha256:{digest}" }}]\n'
            )
            (root / "wheels").mkdir()
            wheel = root / "wheels/poetry.whl"
            script = BOOTSTRAP.replace("#{project}", directory)
            with patch("subprocess.run") as run, contextlib.chdir(root):
                wheel.write_bytes(b"unexpected")
                with self.assertRaisesRegex(SystemExit, "Unverified"):
                    exec(script)
                self.assertEqual(run.call_count, 1)
                self.assertIn("download", run.call_args.args[0])
                wheel.write_bytes(b"expected")
                exec(script)
                self.assertIn("--no-index", run.call_args.args[0])

    def test_casks_print_startup_instructions_only_in_postflight(self):
        for cask in (ROOT / "Casks").glob("*.rb"):
            with self.subTest(cask=cask.name):
                before, after = cask.read_text().split("  postflight_steps do")
                self.assertNotIn("caveats <<", before)
                self.assertNotIn("Start Bitcoin Safe", before)
                self.assertIn("Start Bitcoin Safe", after)
                self.assertIn("Terminal: " + cask.stem.removesuffix("-app") + "\n", after)
                self.assertIn("print_stdout: true", after)
