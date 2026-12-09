"""Remove unchanged Codex branches after their PRs merge into main."""

import json
import os
import re
import subprocess

from tools.publish_release import REF, REPO, run

PREFIXES = ("refs/heads/codex/", "refs/heads/codex-")


def head_repo(pr):
    return (pr["head"]["repo"] or {}).get("full_name")


def cleanup_candidates(heads, merged, opened):
    busy = {
        ref
        for pr in opened
        for ref in (
            pr["base"]["ref"] if pr["base"]["repo"]["full_name"] == REPO else None,
            pr["head"]["ref"] if head_repo(pr) == REPO else None,
        )
        if ref
    }
    return {
        full_ref: pr["head"]["sha"]
        for pr in merged
        if pr["merged_at"]
        and pr["base"]["ref"] == "main"
        and head_repo(pr) == REPO
        and (branch := pr["head"]["ref"]) not in busy
        and (full_ref := "refs/heads/" + branch).startswith(PREFIXES)
        and heads.get(full_ref) == pr["head"]["sha"]
        and re.fullmatch(r"[a-f0-9]{40}", pr["head"]["sha"])
    }


def branch_heads(*patterns):
    if not patterns:
        patterns = tuple(prefix + "*" for prefix in PREFIXES)
    result = run("git", "ls-remote", "--heads", "origin", *patterns)
    return {ref: oid for oid, ref in (line.split() for line in result.splitlines())}


def pulls(query):
    pages = json.loads(run("gh", "api", "--paginate", "--slurp", f"repos/{REPO}/pulls?per_page=100&{query}"))
    return [pr for page in pages for pr in page]


def cleanup():
    if (
        os.environ.get("GITHUB_EVENT_NAME") != "push"
        or os.environ.get("GITHUB_REF") != REF
        or os.environ.get("GITHUB_REPOSITORY") != REPO
    ):
        raise ValueError("Branch cleanup runs only on main in the original repository")
    heads = branch_heads()
    if not heads:
        return
    merged = pulls("state=closed&base=main")
    opened = pulls("state=open")
    for ref, sha in cleanup_candidates(heads, merged, opened).items():
        try:
            # A lease compares against the merged PR's exact head on the remote.
            # A push after the API read therefore cannot be deleted by this job.
            run("git", "push", f"--force-with-lease={ref}:{sha}", "origin", f":{ref}")
        except subprocess.CalledProcessError:
            if branch_heads(ref).get(ref) != sha:
                print(f"Skipped {ref}: branch moved or was already removed.")
                continue
            raise
        print(f"Deleted merged branch {ref.removeprefix('refs/heads/')}.")


if __name__ == "__main__":
    cleanup()
