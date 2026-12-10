import unittest
from scripts.sync_release import select_release, update_formula, version_of


def release(tag, prerelease=False, published="2026-12-10T00:00:00Z", ident=1):
    return dict(tag_name=tag, prerelease=prerelease, draft=False, published_at=published, id=ident)


def mock_api(latest, releases=()):
    def get(path, **kwargs):
        return latest if path == "releases/latest" else list(releases)
    return get


def formula(version, epoch=0):
    scheme = f"  version_scheme {epoch}\n" if epoch else ""
    return f'class BitcoinSafe < Formula\n  url "old"\n  version "{version}"\n{scheme}  sha256 "oldhash"\nend\n'


class ReleaseTests(unittest.TestCase):
    def test_floor(self):
        self.assertIsNone(select_release(mock_api(release("2.4.1"))))

    def test_beta_before_stable_ignored(self):
        beta = release("2.5.0b2", True)
        self.assertIsNone(select_release(mock_api(release("2.4.1"), [beta])))

    def test_latest_not_highest(self):
        current = release("2.5.1")
        self.assertEqual(select_release(mock_api(current, [release("2.6.0")])), current)

    def test_prereleases_never_fallback(self):
        for tag in ("2.5.0b1", "2.5.0rc2", "2.6.0-dev.1"):
            with self.subTest(tag=tag):
                self.assertIsNone(select_release(mock_api(None, [release(tag, True)])))
                self.assertIsNone(select_release(mock_api(release(tag, True))))

    def test_prerelease_tag_marked_stable_ignored(self):
        self.assertIsNone(select_release(mock_api(release("2.5.0rc1"))))

    def test_draft_ignored(self):
        draft = release("2.5.0")
        draft["draft"] = True
        self.assertIsNone(select_release(mock_api(draft)))

    def test_unpublished_ignored(self):
        self.assertIsNone(select_release(mock_api(release("2.5.0", published=None))))

    def test_no_release_list_or_tag_fallback(self):
        def get(path, **kwargs):
            self.assertEqual(path, "releases/latest")
            return None
        self.assertIsNone(select_release(get))

    def test_stable_release_at_floor(self):
        stable = release("2.5.0")
        self.assertEqual(select_release(mock_api(stable, [release("2.6.0rc1", True)])), stable)

    def test_rollback_epoch(self):
        self.assertIn("version_scheme 3", update_formula(formula("2.6.0", 2), "2.5.1", "new", "hash"))

    def test_forward_retains_epoch(self):
        self.assertIn("version_scheme 3", update_formula(formula("2.5.1", 3), "2.6.0", "new", "hash"))

    def test_first_stable(self):
        self.assertIn("version_scheme 1", update_formula(formula("2.5.0-dev.20261209"), "2.5.0", "new", "hash"))

    def test_noop(self):
        old = formula("2.5.1")
        self.assertEqual(old, update_formula(old, "2.5.1", "old", "oldhash"))

    def test_same_version_changed_source_rejected(self):
        with self.assertRaises(ValueError):
            update_formula(formula("2.5.1"), "2.5.1", "new", "hash")

    def test_version_tag(self):
        self.assertEqual(version_of("v2.5.0-beta.1"), ("2.5.0-beta.1", (2, 5, 0)))


if __name__ == "__main__":
    unittest.main()
