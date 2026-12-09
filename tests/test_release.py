import os
import pathlib
import tempfile
import unittest
import zipfile
from unittest import mock

from tools import publish_release as release


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        workspace = tempfile.TemporaryDirectory()
        self.addCleanup(workspace.cleanup)
        self.root = pathlib.Path(workspace.name)
        self.toc = b"## Version: 1.7.0\n"
        for name in (release.TOC, release.CAMELOT_TOC):
            path = self.root / name
            path.parent.mkdir(exist_ok=True)
            path.write_bytes(self.toc)
        docs = self.root / "docs"
        docs.mkdir()
        (docs / "CHANGELOG.md").write_text("# Changelog\n\n## 1.7.0\n\n- One-time writs.\n\n## 1.6.1\n\n- Older.\n")
        dist = self.root / "dist"
        dist.mkdir()
        self.asset = dist / "WaylaidLedger-1.7.0.zip"
        with zipfile.ZipFile(self.asset, "w") as archive:
            archive.writestr(release.TOC, self.toc)
            archive.writestr(release.CAMELOT_TOC, self.toc)

    def test_release_input_uses_current_version_and_its_notes(self):
        self.assertEqual(release.release_input(self.root), ("v1.7.0", self.asset, "- One-time writs."))

    def test_refuses_unmatched_toc_or_extra_zip(self):
        other = self.root / release.CAMELOT_TOC
        other.write_text("## Version: 1.6.1\n")
        with self.assertRaisesRegex(ValueError, "TOCs do not match"):
            release.release_input(self.root)
        other.write_bytes(self.toc)
        (self.asset.parent / "unexpected.zip").touch()
        with self.assertRaisesRegex(ValueError, "Expected only"):
            release.release_input(self.root)

    def test_refuses_zip_from_other_version(self):
        with zipfile.ZipFile(self.asset, "w") as archive:
            archive.writestr(release.TOC, "## Version: 1.6.1\n")
        with self.assertRaisesRegex(ValueError, "tested ZIP does not match"):
            release.release_input(self.root)

    def test_skips_existing_release_with_asset_but_fails_closed_on_conflicts(self):
        published = {
            "tag_name": "v1.7.0",
            "draft": False,
            "prerelease": False,
            "assets": [{"name": self.asset.name, "state": "uploaded"}],
        }
        decision = release.release_decision
        self.assertTrue(decision("v1.7.0", {"v1.6.1"}, [], self.asset.name))
        self.assertFalse(decision("v1.7.0", {"v1.7.0"}, [published], self.asset.name))
        with self.assertRaisesRegex(ValueError, "conflicting"):
            decision("v1.7.0", set(), [dict(published, draft=True)], self.asset.name)
        with self.assertRaisesRegex(ValueError, "conflicting"):
            decision("v1.7.0", {"v1.7.0"}, [dict(published, assets=[])], self.asset.name)
        with self.assertRaisesRegex(ValueError, "already exists"):
            decision("v1.7.0", {"v1.7.0"}, [], self.asset.name)
        with self.assertRaisesRegex(ValueError, "older"):
            decision("v1.7.0", {"v1.10.0"}, [], self.asset.name)

    def test_does_not_call_github_for_pull_request(self):
        with (
            mock.patch.dict(os.environ, {"GITHUB_EVENT_NAME": "pull_request"}),
            mock.patch.object(release, "run") as run,
            self.assertRaisesRegex(ValueError, "main push"),
        ):
            release.publish()
        run.assert_not_called()

    def test_publish_uses_exact_checked_commit_and_test_zip(self):
        sha = "a" * 40
        env = {
            "GITHUB_EVENT_NAME": "push",
            "GITHUB_REF": release.REF,
            "GITHUB_REPOSITORY": release.REPO,
            "GITHUB_SHA": sha,
        }

        def run(*args):
            if args[:2] == ("git", "rev-parse"):
                return sha
            if args[:2] == ("gh", "api"):
                return "[]"
            self.assertEqual(args[:5], ("gh", "release", "create", "v1.7.0", str(self.asset)))
            self.assertEqual(args[args.index("--target") + 1], sha)
            self.assertEqual(pathlib.Path(args[args.index("--notes-file") + 1]).read_text(), "- One-time writs.\n")

        with (
            mock.patch.dict(os.environ, env),
            mock.patch.object(release, "ROOT", self.root),
            mock.patch.object(release, "remote_state", return_value=(sha, {"v1.6.1"})),
            mock.patch.object(release, "run", side_effect=run) as commands,
            mock.patch("builtins.print"),
        ):
            release.publish()
        self.assertEqual(commands.call_count, 3)

        with (
            mock.patch.dict(os.environ, env),
            mock.patch.object(release, "ROOT", self.root),
            mock.patch.object(release, "remote_state", return_value=("b" * 40, {"v1.6.1"})),
            mock.patch.object(release, "run", return_value=sha) as commands,
            mock.patch("builtins.print"),
        ):
            release.publish()
        commands.assert_called_once_with("git", "rev-parse", "HEAD")
