import hashlib
import io
import os
from pathlib import Path
import tarfile
import tempfile
import unittest
from contextlib import redirect_stdout
from unittest.mock import patch

from scripts import sync_release as sync


COMMIT = 'a' * 40
OLD_COMMIT = 'b' * 40
URL = f'https://github.com/{sync.UPSTREAM}/archive/{COMMIT}.tar.gz'
OLD_URL = f'https://github.com/{sync.UPSTREAM}/archive/{OLD_COMMIT}.tar.gz'
CHECKSUM = 'c' * 64


def formula(version='2.5.0-dev.0', revision=0, epoch=0, url=OLD_URL):
    return ('class BitcoinSafeMain < Formula\n'
            f'  url "{url}"\n'
            f'  version "{version}"\n'
            + (f'  version_scheme {epoch}\n' if epoch else '')
            + (f'  revision {revision}\n' if revision else '')
            + f'  sha256 "{"d" * 64}"\n'
            + 'end\n')


def source_archive(version):
    payload = io.BytesIO()
    files = {
        'pyproject.toml': f'[tool.poetry]\nversion = "{version}"\n'.encode(),
        'poetry.lock': b'lock',
        'bitcoin_safe/__main__.py': b'# entrypoint',
        'bitcoin_safe/dynamic_lib_load.py': b'def check_qr_packaging(): pass',
    }
    with tarfile.open(fileobj=payload, mode='w:gz') as archive:
        for path, content in files.items():
            member = tarfile.TarInfo(f'bitcoin-safe-{COMMIT}/{path}')
            member.size = len(content)
            archive.addfile(member, io.BytesIO(content))
    return payload.getvalue()


class MainFormulaPathTests(unittest.TestCase):
    def test_main_formula_path_and_class(self):
        self.assertEqual(sync.NIGHTLY_FORMULA, Path("Formula/bitcoin-safe-main.rb"))
        self.assertTrue(sync.NIGHTLY_FORMULA.read_text().startswith("class BitcoinSafeMain < Formula\n"))


class NightlyTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.nightly = Path(directory.name) / 'bitcoin-safe-main.rb'
        self.stable = Path(directory.name) / 'bitcoin-safe.rb'
        self.stable.write_text('unchanged stable formula\n')
        self.nightly.write_text(formula())
        self.output = Path(directory.name) / 'ci-output'
        for mocked in (
            patch.object(sync, 'NIGHTLY_FORMULA', self.nightly),
            patch.object(sync, 'FORMULA', self.stable),
            patch.object(sync, 'api', return_value={'sha': COMMIT}),
            patch.dict(os.environ, {'GITHUB_OUTPUT': str(self.output)}),
        ):
            mocked.start()
            self.addCleanup(mocked.stop)

    def test_main_only_and_revision_increment(self):
        self.nightly.write_text(formula(revision=3, epoch=2))
        with patch.object(sync, 'archive_info', return_value=(CHECKSUM, '2.5.0')) as fetch:
            old, new = sync.sync_nightly()
        sync.api.assert_called_once_with('commits/main')
        fetch.assert_called_once_with(URL, read_version=True)
        self.assertEqual(sync.field(new, 'url'), URL)
        self.assertEqual(sync.field(new, 'sha256'), CHECKSUM)
        self.assertEqual(sync.field(new, 'version'), '2.5.0-dev.0')
        self.assertEqual(sync.integer_field(new, 'revision'), 4)
        self.assertEqual(sync.integer_field(new, 'version_scheme'), 2)
        self.assertEqual(self.nightly.read_text(), old)

    def test_version_change_resets_revision_advances_scheme(self):
        self.nightly.write_text(formula(revision=4, epoch=2))
        with patch.object(sync, 'archive_info', return_value=(CHECKSUM, '2.5.0a0')):
            _, new = sync.sync_nightly()
        self.assertEqual(sync.field(new, 'version'), '2.5.0a0')
        self.assertEqual(sync.integer_field(new, 'revision'), 0)
        self.assertEqual(sync.integer_field(new, 'version_scheme'), 3)

    def test_rollback_advances_scheme(self):
        self.nightly.write_text(formula('2.6.0-dev.0', revision=5, epoch=3))
        with patch.object(sync, 'archive_info', return_value=(CHECKSUM, '2.5.1')):
            _, new = sync.sync_nightly()
        self.assertEqual(sync.integer_field(new, 'version_scheme'), 4)
        self.assertEqual(sync.integer_field(new, 'revision'), 0)

    def test_already_selected_skips_download(self):
        self.nightly.write_text(formula(url=URL))
        with patch.object(sync, 'archive_info') as fetch:
            old, new = sync.sync_nightly()
        fetch.assert_not_called()
        self.assertEqual(old, new)

    def test_invalid_main_sha(self):
        sync.api.return_value = {'sha': 'not-a-sha'}
        with patch.object(sync, 'archive_info') as fetch, self.assertRaises(ValueError):
            sync.sync_nightly()
        fetch.assert_not_called()

    def test_unsupported_old_commit_rejected(self):
        with patch.object(sync, 'archive_info', return_value=(CHECKSUM, '2.4.1')):
            with self.assertRaises(ValueError):
                sync.sync_nightly()

    def test_archive_read_version_and_checksum(self):
        payload = source_archive('2.5.0a0')
        with patch.object(sync, 'urlopen', return_value=io.BytesIO(payload)):
            _, new = sync.sync_nightly()
        self.assertEqual(sync.field(new, 'version'), '2.5.0a0')
        self.assertEqual(sync.field(new, 'sha256'), hashlib.sha256(payload).hexdigest())

    def test_cli_writes_only_nightly_and_emits_ci_output(self):
        import base64
        with patch.object(sync, 'archive_info', return_value=(CHECKSUM, '2.5.0')), \
                patch('sys.argv', ['sync_release.py', '--nightly']), redirect_stdout(io.StringIO()):
            sync.main()
        self.assertEqual(self.stable.read_text(), 'unchanged stable formula\n')
        self.assertEqual(sync.field(self.nightly.read_text(), 'url'), URL)
        outputs = dict(line.split('=', 1) for line in self.output.read_text().splitlines())
        self.assertEqual(outputs['changed'], 'true')
        self.assertEqual(base64.b64decode(outputs['formula']).decode(), self.nightly.read_text())

    def test_cli_no_change_outputs(self):
        self.nightly.write_text(formula(url=URL))
        with patch('sys.argv', ['sync_release.py', '--nightly']), redirect_stdout(io.StringIO()):
            sync.main()
        self.assertEqual(self.output.read_text(), 'changed=false\n')

    def test_dry_run_never_writes(self):
        with patch.object(sync, 'archive_info', return_value=(CHECKSUM, '2.5.0')), \
                patch('sys.argv', ['sync_release.py', '--nightly', '--dry-run']), redirect_stdout(io.StringIO()) as result:
            sync.main()
        self.assertEqual(self.nightly.read_text(), formula())
        self.assertFalse(self.output.exists())
        self.assertIn(str(self.nightly), result.getvalue())

    def test_modes_mutually_exclusive(self):
        with patch('sys.argv', ['sync_release.py', '--nightly', '--commit', COMMIT]), \
                patch('sys.stderr', new=io.StringIO()), self.assertRaises(SystemExit) as error:
            sync.main()
        self.assertEqual(error.exception.code, 2)
        sync.api.assert_not_called()

    def test_default_cli_still_uses_stable_sync(self):
        with patch.object(sync, 'sync', return_value=('old', 'new')) as stable, \
                patch.object(sync, 'sync_nightly') as nightly, \
                patch('sys.argv', ['sync_release.py']), redirect_stdout(io.StringIO()):
            sync.main()
        stable.assert_called_once_with()
        nightly.assert_not_called()
        self.assertEqual(self.stable.read_text(), 'new')
        self.assertEqual(self.nightly.read_text(), formula())


if __name__ == '__main__':
    unittest.main()
