import argparse
import json
import re
import subprocess


def github(path, *arguments, failure="Could not read release tag identity from GitHub"):
    try:
        response = subprocess.run(["gh", "api", path, *arguments], check=True, capture_output=True,
                                  text=True, timeout=30)
        return json.loads(response.stdout)
    except (OSError, subprocess.SubprocessError, ValueError):
        raise ValueError(failure) from None


def verify_tag(repository, tag, commit):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
        raise ValueError("Expected an owner/repository identity")
    if not re.fullmatch(r"v[0-9][A-Za-z0-9.+-]*", tag):
        raise ValueError("Expected a version release tag")
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("Expected an exact source commit")
    references = github(f"repos/{repository}/git/matching-refs/tags/{tag}")
    if not isinstance(references, list) or any(not isinstance(ref, dict) for ref in references):
        raise ValueError("GitHub returned invalid tag references")
    matches = [ref for ref in references if ref.get("ref") == f"refs/tags/{tag}"]
    if not matches:
        raise ValueError("The release tag does not exist")
    if len(matches) != 1:
        raise ValueError("GitHub returned ambiguous tag references")
    target = matches[0].get("object")
    for _ in range(16):
        if (not isinstance(target, dict) or not isinstance(target.get("sha"), str)
                or not re.fullmatch(r"[0-9a-f]{40}", target["sha"])):
            raise ValueError("GitHub returned an invalid tag target")
        if target.get("type") == "commit":
            if target["sha"] != commit:
                raise ValueError("Release tag does not match the verified source commit")
            return
        if target.get("type") != "tag":
            raise ValueError("Release tag does not resolve to a commit")
        annotated = github(f"repos/{repository}/git/tags/{target['sha']}")
        target = annotated.get("object") if isinstance(annotated, dict) else None
    raise ValueError("Release tag nesting exceeds the verification limit")


RELEASE_TAG = r"v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"


def highest_published_release(pages):
    if not isinstance(pages, list) or any(not isinstance(page, list) for page in pages):
        raise ValueError("GitHub returned invalid release pages")
    versions = []
    for release in (release for page in pages for release in page):
        if (not isinstance(release, dict) or not isinstance(release.get("tag_name"), str)
                or not isinstance(release.get("draft"), bool)
                or not isinstance(release.get("prerelease"), bool)):
            raise ValueError("GitHub returned invalid release metadata")
        match = re.fullmatch(RELEASE_TAG, release["tag_name"])
        if match and not release["draft"] and not release["prerelease"]:
            versions.append(tuple(map(int, match.groups())))
    return max(versions, default=None)


def require_newer_than_published(repository, tag):
    if not re.fullmatch(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+", repository):
        raise ValueError("Expected an owner/repository identity")
    match = re.fullmatch(RELEASE_TAG, tag)
    if not match:
        raise ValueError("Expected a vX.Y.Z release tag")
    published = highest_published_release(
        github(f"repos/{repository}/releases?per_page=100", "--paginate", "--slurp",
               failure="Could not read published releases from GitHub"))
    if published is not None and tuple(map(int, match.groups())) <= published:
        raise ValueError(f"{tag} is not newer than the published release v{'.'.join(map(str, published))}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--repository", required=True)
    parser.add_argument("--tag", required=True)
    parser.add_argument("--commit", required=True)
    parser.add_argument("--newer-than-published", action="store_true",
                        help="Also require the tag to be newer than every published release")
    args = parser.parse_args()
    try:
        if args.newer_than_published:
            require_newer_than_published(args.repository, args.tag)
        verify_tag(args.repository, args.tag, args.commit)
    except ValueError as error:
        parser.error(str(error))


if __name__ == "__main__":
    main()
