#!/usr/bin/env python3
"""Synchronize the tap with upstream releases, not the highest version number."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import tarfile
import tempfile
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import Request, urlopen

UPSTREAM = "andreasgriffin/bitcoin-safe"
MINIMUM = (2, 5, 0)  # Older releases use ZBar.
FORMULA = Path("Formula/bitcoin-safe.rb")
NIGHTLY_FORMULA = Path("Formula/bitcoin-safe-main.rb")
VERSION = re.compile(r"v?(\d+)\.(\d+)\.(\d+)(?:[-.]?(?:alpha|beta|rc|a|b|dev)[.-]?\d+)?", re.I)


def version_of(tag):
    match = VERSION.fullmatch(tag)
    if not match:
        raise ValueError(f"Unsupported release tag: {tag!r}")
    return tag.removeprefix("v"), tuple(map(int, match.groups()))


def eligible(release):
    if release["draft"] or release["prerelease"] or not release.get("published_at"):
        return False
    # Also reject prerelease-looking tags accidentally marked as stable.
    if not re.fullmatch(r"v?\d+\.\d+\.\d+", release["tag_name"]):
        return False
    return version_of(release["tag_name"])[1] >= MINIMUM


def api(path, missing_ok=False):
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "bitcoin-safe-tap-sync"}
    if token := os.environ.get("GH_TOKEN"):
        headers["Authorization"] = f"Bearer {token}"
    request = Request(f"https://api.github.com/repos/{UPSTREAM}/{path}", headers=headers)
    try:
        with urlopen(request, timeout=60) as response:
            return json.load(response)
    except HTTPError as exc:
        if missing_ok and exc.code == 404:
            return None
        raise


def select_release(get=api):
    # GitHub's Latest endpoint excludes drafts and prereleases. Never fall
    # back to the release list or tags, even if no eligible stable release exists.
    latest = get("releases/latest", missing_ok=True)
    return latest if latest and eligible(latest) else None


def field(formula, name):
    matches = re.findall(rf'^  {name} "([^"\n]+)"$', formula, re.M)
    if len(matches) != 1:
        raise ValueError(f"Expected exactly one top-level {name} field")
    return matches[0]


def integer_field(formula, name):
    matches = re.findall(rf'^  {name} (\d+)$', formula, re.M)
    if len(matches) > 1:
        raise ValueError(f"Duplicate {name} field")
    return int(matches[0]) if matches else 0


def rewrite_formula(old, version, url, checksum, epoch, revision=0):
    new = old
    for name, value in (("url", url), ("version", version), ("sha256", checksum)):
        field(new, name)
        new = re.sub(rf'^  {name} "[^"\n]+"$', lambda _: f'  {name} "{value}"', new, count=1, flags=re.M)
    new = re.sub(r'^  (?:version_scheme|revision) \d+\n', '', new, flags=re.M)
    # Homebrew orders these after sha256 and license, with revision first.
    extra = (f"  revision {revision}\n" if revision else "") + (f"  version_scheme {epoch}\n" if epoch else "")
    if extra:
        anchor = "license" if re.search(r"^  license ", new, re.M) else "sha256"
        new = re.sub(rf"^(  {anchor} [^\n]+\n)", lambda m: m.group(1) + extra, new, count=1, flags=re.M)
    return new


def update_formula(old, version, url, checksum):
    if (field(old, "version"), field(old, "url"), field(old, "sha256")) == (version, url, checksum):
        return old
    previous = field(old, "version")
    # Refuse silent replacement of an already pinned release at the same version.
    if previous == version:
        raise ValueError("Same release version now resolves to different source/checksum; investigate before updating")
    epoch = integer_field(old, "version_scheme")
    normal = re.fullmatch(r"\d+\.\d+\.\d+", previous) and re.fullmatch(r"\d+\.\d+\.\d+", version)
    # Normal numeric upgrades need no epoch change. For rollback and every
    # transition from the initial development snapshot, increment the epoch.
    if not normal or version_of(version)[1] <= version_of(previous)[1]:
        epoch += 1
    return rewrite_formula(old, version, url, checksum, epoch).replace("; initial development snapshot", "")


def manual_version(source_version):
    version, numeric = version_of(source_version)
    if numeric < MINIMUM:
        raise ValueError("Commit version is below the minimum supported version 2.5.0")
    # A commit with a stable-looking source version is not necessarily a release.
    # Reserve stable formula versions for the automatic release synchronizer.
    # Using a distinct dev suffix also lets automation resume at the same base version.
    if re.fullmatch(r"\d+\.\d+\.\d+", version):
        return version + "-dev.0"
    return version


def update_manual_formula(old, version, url, checksum, *, force=False):
    previous = field(old, "version")
    if not force and (previous, field(old, "url"), field(old, "sha256")) == (version, url, checksum):
        return old
    epoch = integer_field(old, "version_scheme")
    if previous == version:
        revision = integer_field(old, "revision") + 1
    else:
        revision = 0
        # Homebrew does not use PEP 440 ordering. Conservatively advance the
        # scheme on every differing prerelease version (and on a downgrade).
        # This also handles the previous date-based development version.
        normal = re.fullmatch(r"\d+\.\d+\.\d+", previous) and re.fullmatch(r"\d+\.\d+\.\d+", version)
        if not normal or version_of(version)[1] <= version_of(previous)[1]:
            epoch += 1
    # Preserve the initial development marker: stable sync must still tolerate
    # the absence of a stable release before the first one has been published.
    return rewrite_formula(old, version, url, checksum, epoch, revision)


def archive_info(url, *, read_version=False):
    # No API token is sent to the archive host. Never execute or extract source.
    digest = hashlib.sha256()
    with tempfile.TemporaryFile() as archive:
        with urlopen(Request(url, headers={"User-Agent": "bitcoin-safe-tap-sync"}), timeout=120) as response:
            while chunk := response.read(1024 * 1024):
                digest.update(chunk)
                archive.write(chunk)
        archive.seek(0)
        with tarfile.open(fileobj=archive, mode="r:gz") as tar:
            files = {m.name.split("/", 1)[-1]: m for m in tar if m.isfile()}
            for required in ("pyproject.toml", "poetry.lock", "bitcoin_safe/__main__.py", "bitcoin_safe/dynamic_lib_load.py"):
                if required not in files:
                    raise ValueError(f"Missing required source file: {required}")
            with tar.extractfile(files["bitcoin_safe/dynamic_lib_load.py"]) as code:
                if b"def check_qr_packaging(" not in code.read():
                    raise ValueError("Release lacks ZXing smoke test required by this formula")
            version = None
            if read_version:
                # Keep Python 3.10 compatibility for the unattended stable mode.
                try:
                    import tomllib
                except ModuleNotFoundError as exc:
                    raise RuntimeError("Manual commit mode requires Python 3.11 or newer") from exc
                with tar.extractfile(files["pyproject.toml"]) as config:
                    metadata = tomllib.load(config)
                version = metadata["tool"]["poetry"]["version"]
                if not isinstance(version, str):
                    raise ValueError("Expected a string version in pyproject.toml")
    return digest.hexdigest(), version


def archive_checksum(url):
    return archive_info(url)[0]


def sync_commit(commit_hash):
    if not re.fullmatch(r"[0-9a-fA-F]{7,40}", commit_hash):
        raise ValueError("Provide a full or abbreviated hexadecimal commit SHA (7–40 characters)")
    requested = commit_hash.lower()
    commit = api(f"commits/{requested}")["sha"]
    if not re.fullmatch(r"[0-9a-f]{40}", commit) or not commit.startswith(requested):
        raise ValueError("GitHub returned an unexpected commit SHA")
    url = f"https://github.com/{UPSTREAM}/archive/{commit}.tar.gz"
    old = FORMULA.read_text()
    if field(old, "url") == url:
        print(f"Commit {commit} is already selected; nothing to do.")
        return old, old
    checksum, source_version = archive_info(url, read_version=True)
    version = manual_version(source_version)
    new = update_manual_formula(old, version, url, checksum)
    print(f"Selected manual commit {commit} (upstream version {source_version})")
    print(f"Formula version: {field(old, 'version')} -> {version}")
    for name in ("revision", "version_scheme"):
        print(f"{name}: {integer_field(old, name)} -> {integer_field(new, name)}")
    print(f"SHA-256: {checksum}")
    print("Note: the stable-release workflow can replace this snapshot when an eligible release exists.")
    return old, new


def sync_nightly(*, force=False):
    """Pin the latest upstream main commit independently of the stable channel."""
    commit = api("commits/main")["sha"]
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("GitHub returned an unexpected main commit SHA")
    url = f"https://github.com/{UPSTREAM}/archive/{commit}.tar.gz"
    old = NIGHTLY_FORMULA.read_text()
    same_commit = field(old, "url") == url
    if same_commit and not force:
        print(f"Nightly already tracks {commit}; nothing to do.")
        return old, old
    checksum, source_version = archive_info(url, read_version=True)
    version = manual_version(source_version)
    if same_commit:
        # A forced rebuild must not silently replace an already pinned archive.
        if (field(old, "version"), field(old, "sha256")) != (version, checksum):
            raise ValueError("Pinned main archive version/checksum changed; investigate before rebuilding")
        print("Forcing a rebuild of the current main snapshot.")
    new = update_manual_formula(old, version, url, checksum, force=force)
    print(f"Selected nightly main commit {commit} (upstream version {source_version})")
    print(f"Formula version: {field(old, 'version')} -> {version}")
    for name in ("revision", "version_scheme"):
        print(f"{name}: {integer_field(old, name)} -> {integer_field(new, name)}")
    print(f"SHA-256: {checksum}")
    return old, new


def sync():
    old = FORMULA.read_text()
    release = select_release()
    if release is None:
        if "initial development snapshot" not in old:
            raise RuntimeError("No eligible stable release remains; the tap is unchanged. Review or disable the formula manually.")
        print("No eligible stable release yet; keeping the initial development snapshot.")
        return old, old
    tag = release["tag_name"]
    version, _ = version_of(tag)
    commit = api(f"commits/{quote(tag, safe='')}")["sha"]
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Unexpected commit SHA")
    url = f"https://github.com/{UPSTREAM}/archive/{commit}.tar.gz"
    print(f"Selected {tag} at {commit}")
    # Skip the archive download for an already tracked immutable commit.
    if field(old, "version") == version and field(old, "url") == url:
        return old, old
    checksum = archive_checksum(url)
    return old, update_formula(old, version, url, checksum)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--commit", metavar="SHA", help="Select an upstream commit manually (Python 3.11+)")
    mode.add_argument("--nightly", action="store_true", help="Track upstream main in the separate nightly formula (Python 3.11+)")
    parser.add_argument("--dry-run", action="store_true", help="Preview changes without writing files or CI outputs")
    parser.add_argument("--force", action="store_true", help="Rebuild the current main snapshot even if the commit is unchanged (requires --nightly)")
    args = parser.parse_args()
    if args.force and not args.nightly:
        parser.error("--force requires --nightly")
    formula_path = NIGHTLY_FORMULA if args.nightly else FORMULA
    if args.nightly:
        old, new = sync_nightly(force=args.force)
    elif args.commit:
        old, new = sync_commit(args.commit)
    else:
        old, new = sync()
    changed = old != new
    if args.dry_run:
        import difflib
        print("".join(difflib.unified_diff(old.splitlines(True), new.splitlines(True),
                                         fromfile=str(formula_path), tofile=str(formula_path))), end="")
        print(f"Dry run: would change formula: {changed}")
        return
    if changed:
        formula_path.write_text(new)
    print(f"Formula changed: {changed}")
    if args.commit:
        return  # Manual mode never emits stable workflow outputs.
    if output := os.environ.get("GITHUB_OUTPUT"):
        with open(output, "a") as stream:
            stream.write(f"changed={str(changed).lower()}\n")
            if changed:
                stream.write(f"formula={base64.b64encode(new.encode()).decode()}\n")


if __name__ == "__main__":
    main()
