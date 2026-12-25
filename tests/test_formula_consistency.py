"""Keep standalone Homebrew recipes in sync without cross-formula Ruby imports."""
from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]


def shared_block(formula, start):
    match = re.search(rf"^  {re.escape(start)}\n.*?^  end$", formula, re.M | re.S)
    if match is None:
        raise AssertionError(f"Missing formula block: {start}")
    return match.group()


class FormulaConsistencyTests(unittest.TestCase):
    def test_install_and_smoke_test_match(self):
        stable = (ROOT / "Formula/bitcoin-safe.rb").read_text()
        nightly = (ROOT / "Formula/bitcoin-safe-main.rb").read_text()
        # Only the executable name and package-aware update override differ.
        override = (
            "      export BITCOIN_SAFE_HOMEBREW_FORMULA="
            "andreasgriffin/bitcoin-safe/bitcoin-safe-main\n"
        )
        self.assertEqual(nightly.count(override), 1)
        normalized = nightly.replace(override, "").replace("bitcoin-safe-main", "bitcoin-safe")
        for start in ('resource "cpython" do', "def install", "test do"):
            with self.subTest(block=start):
                self.assertEqual(shared_block(stable, start), shared_block(normalized, start))
