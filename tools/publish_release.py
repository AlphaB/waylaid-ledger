"""Publish the tested install artifact for a new stable version on main."""

import json
import os
import pathlib
import re
import subprocess
import tempfile
import zipfile

REPO = "AlphaB/waylaid-ledger"
REF = "refs/heads/main"
STABLE = r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)"
ROOT = pathlib.Path(__file__).resolve().parents[1]
TOC = "WaylaidLedger/WaylaidLedger.toc"
CAMELOT_TOC = "WaylaidLedger/WaylaidLedger_Camelot.toc"


def version_number(tag):
    return tuple(map(int, tag.removeprefix("v").split(".")))


def release_input(root):
    toc = (root / TOC).read_bytes()
    if toc != (root / CAMELOT_TOC).read_bytes():
        raise ValueError("The two TOCs do not match")
    versions = re.findall(r"^## Version: (" + STABLE + r")\s*$", toc.decode(), re.MULTILINE)
    if len(versions) != 1:
        raise ValueError("Expected exactly one stable version in the TOC")
    version = versions[0]
    asset = root / "dist" / f"WaylaidLedger-{version}.zip"
    if list(asset.parent.glob("*.zip")) != [asset]:
        raise ValueError(f"Expected only the tested {asset.name}")
    with zipfile.ZipFile(asset) as archive:
        if archive.testzip() is not None or any(archive.read(path) != toc for path in (TOC, CAMELOT_TOC)):
            raise ValueError("The tested ZIP does not match the release TOCs")
    sections = re.split(r"^## ", (root / "docs/CHANGELOG.md").read_text(), flags=re.MULTILINE)[1:]
    notes = [
        body.strip() for section in sections for heading, _, body in [section.partition("\n")] if heading == version
    ]
    if len(notes) != 1 or not notes[0]:
        raise ValueError(f"Add one player-facing changelog entry for {version}")
    return f"v{version}", asset, notes[0]


def run(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True).strip()


def remote_state():
    refs = dict(
        (ref, oid) for oid, ref in (line.split() for line in run("git", "ls-remote", "--refs", "origin").splitlines())
    )
    tags = {ref.removeprefix("refs/tags/") for ref in refs if re.fullmatch(r"refs/tags/v" + STABLE, ref)}
    return refs.get(REF), tags


def release_decision(tag, tags, releases, asset_name):
    matching = [release for release in releases if release["tag_name"] == tag]
    if matching:
        if (
            len(matching) == 1
            and tag in tags
            and not matching[0]["draft"]
            and not matching[0]["prerelease"]
            and any(asset["name"] == asset_name and asset["state"] == "uploaded" for asset in matching[0]["assets"])
        ):
            return False
        raise ValueError(f"An incomplete or conflicting {tag} release already exists; inspect it before rerunning")
    if tag in tags:
        raise ValueError(f"{tag} already exists without the matching release; won't overwrite it")
    if any(version_number(previous) > version_number(tag) for previous in tags):
        raise ValueError(f"{tag} is older than an existing stable tag")
    return True


def publish():
    sha = os.environ.get("GITHUB_SHA", "")
    if (
        os.environ.get("GITHUB_EVENT_NAME") != "push"
        or os.environ.get("GITHUB_REF") != REF
        or os.environ.get("GITHUB_REPOSITORY") != REPO
        or not re.fullmatch(r"[a-f0-9]{40}", sha)
        or run("git", "rev-parse", "HEAD") != sha
    ):
        raise ValueError("Release requires the tested main push in the original repository")
    tag, asset, notes = release_input(ROOT)
    main, tags = remote_state()
    if main != sha:
        print("A newer main push superseded this run; nothing published.")
        return
    pages = json.loads(run("gh", "api", "--paginate", "--slurp", f"repos/{REPO}/releases?per_page=100"))
    if not release_decision(tag, tags, [release for page in pages for release in page], asset.name):
        print(f"{tag} already published with the install ZIP; nothing changed.")
        return
    # Re-check main and tags after reading releases. gh uploads the asset to a
    # draft first, then publishes. Do not retry an uncertain create or replace
    # an existing release; its partial draft is left for inspection.
    current_main, current_tags = remote_state()
    if current_main != sha:
        print("A newer main push superseded this run; nothing published.")
        return
    if current_tags != tags:
        raise ValueError("Stable tags changed during release preparation; inspect and rerun")
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8") as notes_file:
        notes_file.write(notes + "\n")
        notes_file.flush()
        print(
            run(
                "gh",
                "release",
                "create",
                tag,
                str(asset),
                "--repo",
                REPO,
                "--target",
                sha,
                "--title",
                f"Waylaid Navigator {tag[1:]}",
                "--notes-file",
                notes_file.name,
                "--latest",
            )
        )


if __name__ == "__main__":
    publish()
