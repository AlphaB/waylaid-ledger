import os
import unittest
from unittest import mock

from tools import cleanup_branches as cleanup


def pr(branch, sha, merged=True, base="main", repo=cleanup.REPO):
    return {
        "merged_at": "2026-12-09" if merged else None,
        "head": {"ref": branch, "sha": sha, "repo": {"full_name": repo}},
        "base": {"ref": base, "repo": {"full_name": cleanup.REPO}},
    }


class CleanupTests(unittest.TestCase):
    def test_only_exact_same_repo_merged_codex_heads_are_eligible(self):
        sha, new = "a" * 40, "b" * 40
        heads = {
            "refs/heads/codex/merged": sha,
            "refs/heads/codex-legacy": sha,
            "refs/heads/codex-legacy-moved": new,
            "refs/heads/codexample": sha,
            "refs/heads/codex/active": sha,
            "refs/heads/codex/moved": new,
            "refs/heads/codex/fork": sha,
            "refs/heads/codex/stack": sha,
            "refs/heads/feature/user-work": sha,
            "refs/heads/codex/not-main": sha,
            "refs/heads/codex/closed": sha,
        }
        merged = [
            pr("codex/merged", sha),
            pr("codex-legacy", sha),
            pr("codex-legacy-moved", sha),
            pr("codexample", sha),
            pr("codex/active", sha),
            pr("codex/moved", sha),
            pr("codex/fork", sha, repo="someone/waylaid-ledger"),
            pr("codex/stack", sha),
            pr("feature/user-work", sha),
            pr("codex/not-main", sha, base="development"),
            pr("codex/closed", sha, merged=False),
        ]
        opened = [
            pr("codex/active", sha, merged=False),
            pr("new-feature", sha, merged=False, base="codex/stack"),
        ]
        self.assertEqual(
            cleanup.cleanup_candidates(heads, merged, opened),
            {"refs/heads/codex/merged": sha, "refs/heads/codex-legacy": sha},
        )

    def test_source_controls_branch_deletion_with_an_exact_lease(self):
        branch, sha = "codex/merged", "b" * 40
        ref = f"refs/heads/{branch}"
        env = {
            "GITHUB_EVENT_NAME": "push",
            "GITHUB_REF": cleanup.REF,
            "GITHUB_REPOSITORY": cleanup.REPO,
        }
        with (
            mock.patch.dict(os.environ, env),
            mock.patch.object(cleanup, "branch_heads", return_value={ref: sha}),
            mock.patch.object(cleanup, "pulls", side_effect=[[pr(branch, sha)], []]),
            mock.patch.object(cleanup, "run") as git,
            mock.patch("builtins.print"),
        ):
            cleanup.cleanup()
        git.assert_called_once_with("git", "push", f"--force-with-lease={ref}:{sha}", "origin", f":{ref}")
