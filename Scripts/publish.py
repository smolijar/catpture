"""Allocate versions and publish verified assets. Only run on a tested main commit."""
import json
import os
import plistlib
import re
import subprocess
import sys
from pathlib import Path

from release import (APP, ASSETS, FEED, KEY_ID, PAYLOADS, PLAN, REPO, check_feed,
                     output, require, run, sha256, verify_app, verify_archive)

FILES = (*PAYLOADS, "SHA256SUMS")
MARKER = re.compile(r"<!-- catpture: ([a-f0-9]{40}) ([1-9][0-9]*) ([a-f0-9]{64}) -->")


def api(endpoint, method="GET", **fields):
    command = ["gh", "api", f"repos/{REPO}/{endpoint}", "--method", method]
    if fields:
        command += ["--input", "-"]
    return json.loads(subprocess.check_output(command, input=json.dumps(fields).encode() if fields else None))


def version_tuple(text):
    require(re.fullmatch(r"(?:0|[1-9]\d*)(?:\.(?:0|[1-9]\d*)){2}", text), f"Invalid version {text}")
    return tuple(map(int, text.split(".")))


def allocate(sha, releases, base, build):
    """No changes to the checkout or published tags. A rerun reuses its own draft."""
    published = [r for r in releases if not r["draft"] and not r["prerelease"]]
    require(all(r["tag_name"].startswith("v") for r in published), "Unexpected release tag")
    version = version_tuple(base)
    previous = None
    if published:
        last = max(published, key=lambda r: version_tuple(r["tag_name"][1:]))
        previous = last["tag_name"]
        marker = MARKER.search(last["body"] or "")
        require(marker and marker[3] == KEY_ID, "Missing release metadata or signing keys changed")
        if marker[1] == sha:
            return None
        major, minor, patch = version_tuple(previous[1:])
        version = max(version, (major, minor, patch + 1))
        build = max(build, int(marker[2]) + 1)
    tag = "v" + ".".join(map(str, version))
    draft = None
    for release in releases:
        if release["tag_name"] == tag:
            require(release["draft"] and release["target_commitish"] == sha and
                    f"<!-- catpture: {sha} {build} {KEY_ID} -->" in (release["body"] or ""),
                    f"{tag} already exists. Review it before retrying.")
            draft = release["id"]
    return dict(tag=tag, build=build, sha=sha, previous=previous, draft=draft)


def current_plan():
    sha = os.environ["GITHUB_SHA"]
    require(os.environ["GITHUB_REPOSITORY"] == REPO and os.environ["GITHUB_REF"] == "refs/heads/main",
            "Releases only run on the upstream main branch")
    require(output("git", "rev-parse", "HEAD") == sha, "Checkout differs from tested commit")
    if api("commits/main")["sha"] != sha:
        print("Skipping superseded main commit.")
        return None
    info = plistlib.loads(Path("Resources/Info.plist").read_bytes())
    return allocate(sha, api("releases?per_page=100"), info["CFBundleShortVersionString"],
                    int(info["CFBundleVersion"]))


def plan():
    publication = current_plan()
    if publication:
        PLAN.parent.mkdir(exist_ok=True)
        PLAN.write_text(json.dumps(publication))
        with open(os.environ["GITHUB_OUTPUT"], "a") as out:
            print("version=" + publication["tag"][1:], file=out)
            print("build=" + str(publication["build"]), file=out)
        print(f"Preparing {publication['tag']} (build {publication['build']})")
    else:
        print("No new release required.")


def notes(p):
    changes = f"https://github.com/{REPO}/compare/{p['previous']}...{p['tag']}" if p["previous"] else None
    return "\n\n".join([
        f"<!-- catpture: {p['sha']} {p['build']} {KEY_ID} -->",
        "**Windows x64** · Run the unsigned setup EXE to install for your account.\n\n"
        "**Linux x86_64** · Use the AppImage or install the DEB on Debian 12+ or Ubuntu 24.04+.\n\n"
        "**macOS 15+** · Drag the universal app into Applications. This build is self-signed and Apple has not notarized it.",
        "Press **Ctrl+Shift+A** on Windows and X11 or **⇧⌘A** on Mac. Wayland uses the system screenshot picker. "
        f"[Installation and platform differences](https://github.com/{REPO}#install)",
        f"[Changes since {p['previous']}]({changes})" if changes else "First public preview.",
        f"[Tested source](https://github.com/{REPO}/commit/{p['sha']})"
    ])


def validate_assets(assets, digests):
    require(len(assets) == len(digests) and {a["name"] for a in assets} == set(digests),
            "Draft has missing or unexpected files")
    for a in assets:
        require(a["state"] == "uploaded" and a.get("digest") == "sha256:" + digests[a["name"]],
                f"Upload verification failed for {a['name']}")


def publish():
    p = json.loads(PLAN.read_text())
    tag = p["tag"]
    info = verify_app(APP)
    require((info["CFBundleShortVersionString"], info["CFBundleVersion"]) == (tag[1:], str(p["build"])),
            "Bundle does not match planned version")
    verify_archive(ASSETS, check_feed(ASSETS / FEED, tag[1:], p["build"]))
    run("shasum", "-a", "256", "-c", "SHA256SUMS", cwd=ASSETS)
    digests = {name: sha256(ASSETS / name) for name in FILES}
    now = current_plan()
    if not now:
        return
    require(now == p, "Release plan changed during build")
    draft_id = p["draft"]
    if not draft_id:
        draft = api("releases", "POST", tag_name=tag, name=f"Catpture {tag[1:]}", target_commitish=p["sha"],
                    draft=True, body=notes(p))
        draft_id = draft["id"]
    run("gh", "release", "upload", tag, "--repo", REPO, "--clobber", *(ASSETS / name for name in FILES))
    endpoint = f"releases/{draft_id}"
    draft = api(endpoint)
    require(draft["draft"] and draft["target_commitish"] == p["sha"] and draft["tag_name"] == tag,
            "Unexpected draft metadata")
    validate_assets(draft["assets"], digests)
    release = api(endpoint, "PATCH", draft=False, make_latest="true")
    require(not release["draft"] and api("releases/latest")["id"] == draft_id, "Release is not latest")
    require(api(f"commits/{tag}")["sha"] == p["sha"], "Release tag differs from tested source")
    print(release["html_url"])


if __name__ == "__main__":
    {"plan": plan, "publish": publish}[sys.argv[1]]()
