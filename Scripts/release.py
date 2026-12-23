"""Build, validate, and publish an immutable Catpture release from the tested commit."""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

REPO = "smolijar/catpture"
RELEASES = f"https://github.com/{REPO}/releases"
APP = Path(".build/distribution/Catpture.app")
PLAN = Path(".build/publication.json")
ASSETS = Path("dist/release")
ZIP = "Catpture-macos-universal.app.zip"
DMG = "Catpture-macos-universal.dmg"
FEED = "appcast.xml"
WINDOWS = "Catpture-windows-x64-setup.exe"
APPIMAGE = "Catpture-linux-x86_64.AppImage"
DEB = "Catpture-linux-amd64.deb"
DESKTOP = (WINDOWS, APPIMAGE, DEB)
PAYLOADS = (ZIP, DMG, FEED, *DESKTOP)
SPARKLE = Path(".build/vendor/sparkle/bin")
NS = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
PINS = json.loads(Path("Resources/Release.json").read_text())
KEY_ID = hashlib.sha256(json.dumps(PINS, sort_keys=True).encode()).hexdigest()
IDENTIFIER = "app.catpture.desktop"


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def run(*args, **kwargs):
    subprocess.run(args, check=True, **kwargs)


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def stage_desktop(version, source=Path(".build/desktop-artifact"), target=ASSETS):
    """Only import the three tested installers. Never execute files from another job."""
    require((source / "version.txt").read_text().strip() == version, "Installer release version mismatch")
    checksums = (source / "SHA256SUMS").read_text().splitlines()
    require(len(checksums) == len(DESKTOP), "Incomplete desktop manifest")
    for name in DESKTOP:
        path = source / name
        require(path.is_file() and not path.is_symlink(), f"Missing installer: {name}")
        require(f"{sha256(path)}  {name}" in checksums, f"Corrupt installer: {name}")
        with path.open("rb") as file:
            header = file.read(64)
            if name == WINDOWS:
                file.seek(int.from_bytes(header[60:64], "little"))
                valid = header[:2] == b"MZ" and file.read(6) == b"PE\0\0\x64\x86"
            elif name == APPIMAGE:
                valid = (header[:5] == b"\x7fELF\x02" and header[8:11] == b"AI\x02"
                         and header[18:20] == b"\x3e\0")
            else:
                valid = header.startswith(b"!<arch>\ndebian-binary")
            require(valid, f"Invalid installer format: {name}")
    target.mkdir(parents=True, exist_ok=True)
    for name in DESKTOP:
        shutil.copyfile(source / name, target / name)
    (target / APPIMAGE).chmod(0o755)


def verify_app(bundle, signed=True):
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    require(info["CFBundleIdentifier"] == IDENTIFIER and info["CFBundleExecutable"] == "Catpture",
            "Wrong app bundle")
    require(info["SUPublicEDKey"] == PINS["sparklePublicKey"] and
            info["SUFeedURL"] == f"{RELEASES}/latest/download/{FEED}", "Incorrect update configuration")
    for option in ("SURequireSignedFeed", "SURequireFeedBundleIdentifier", "SUVerifyUpdateBeforeExtraction"):
        require(info[option] is True, f"Missing update protection: {option}")
    binary = bundle / "Contents/MacOS/Catpture"
    framework = bundle / "Contents/Frameworks/Sparkle.framework"
    require("@rpath/Sparkle.framework/" in output("otool", "-L", binary), "Missing Sparkle linkage")
    require("@executable_path/../Frameworks" in output("otool", "-l", binary), "Missing framework search path")
    for path in (binary, framework / "Sparkle", framework / "Autoupdate",
                 framework / "Updater.app/Contents/MacOS/Updater"):
        run("lipo", path, "-verify_arch", "arm64", "x86_64")
    run("codesign", "--verify", "--deep", "--strict", "--all-architectures", bundle)
    if signed:
        with tempfile.TemporaryDirectory() as work:
            for arch in ("arm64", "x86_64"):
                prefix = Path(work) / arch
                run("codesign", "-d", "--arch", arch, f"--extract-certificates={prefix}", bundle)
                require(sha256(Path(str(prefix) + "0")) == PINS["certificateSHA256"], "Unexpected app signer")
    return info


def package():
    info = verify_app(APP)
    ASSETS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        image = folder / "image"
        image.mkdir()
        run("ditto", APP, image / APP.name)
        (image / "Applications").symlink_to("/Applications")
        run("hdiutil", "create", "-quiet", "-format", "UDZO", "-fs", "HFS+", "-volname", "Catpture",
            "-srcfolder", image, folder / DMG)
        run("hdiutil", "verify", "-quiet", folder / DMG)
        run("ditto", "-c", "-k", "--keepParent", "--sequesterRsrc", APP, folder / ZIP)
        run("ditto", "-x", "-k", folder / ZIP, folder / "check")
        require(verify_app(folder / "check" / APP.name) == info, "Archive round trip changed the app")
        for name in (ZIP, DMG):
            shutil.move(str(folder / name), str(ASSETS / name))


def download_url(version):
    return f"{RELEASES}/download/v{version}/"


def check_feed(path, version, build):
    channel = ET.parse(path).find("channel")
    require(channel is not None and len(channel.findall("item")) == 1, "Expected one signed update")
    require(channel.findtext(NS + "bundleIdentifier") == IDENTIFIER, "Missing feed bundle identifier")
    item = channel.find("item")
    enclosure = item.find("enclosure")
    require(item.findtext(NS + "version") == str(build) and
            item.findtext(NS + "shortVersionString") == version, "Incorrect update version")
    require(enclosure.get("url") == download_url(version) + ZIP and
            enclosure.get("length") == str((path.parent / ZIP).stat().st_size), "Incorrect update URL or size")
    return enclosure.attrib[NS + "edSignature"]


def feed():
    key = os.environ.pop("SPARKLE_PRIVATE_KEY").strip().encode()
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    version, build = info["CFBundleShortVersionString"], info["CFBundleVersion"]
    # Generate from the exact published ZIP. A separate folder avoids a second DMG enclosure.
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        shutil.copyfile(ASSETS / ZIP, folder / ZIP)
        run(SPARKLE / "generate_appcast", "--ed-key-file", "-", "--maximum-deltas", "0",
            "--download-url-prefix", download_url(version), folder, input=key)
        shutil.copyfile(folder / FEED, ASSETS / FEED)
    signature = check_feed(ASSETS / FEED, version, build)
    for args in [(ASSETS / FEED,), (ASSETS / ZIP, signature)]:
        run(SPARKLE / "sign_update", "--ed-key-file", "-", "--verify", *args, input=key)
    # Verify with the public key in the app, independently of the signing credential.
    verify_archive(ASSETS, signature)
    (ASSETS / "SHA256SUMS").write_text("".join(
        f"{sha256(ASSETS / name)}  {name}\n" for name in PAYLOADS))


def verify_archive(folder, signature):
    feed_bytes = (folder / FEED).read_bytes()
    xml, _, trailer = feed_bytes.rpartition(b"<!-- sparkle-signatures:")
    signed = re.fullmatch(rb"\s*edSignature: (\S+)\s+length: (\d+)\s*-->\s*", trailer)
    require(signed and len(xml) == int(signed[2]), "Invalid signed appcast length or trailer")
    run("swift", "-module-cache-path", ".build/cache/clang", "Scripts/VerifyUpdate.swift",
        PINS["sparklePublicKey"], folder / ZIP, signature, folder / FEED, str(len(xml)), signed[1].decode())


if __name__ == "__main__":
    {"smoke": lambda: verify_app(APP, signed=False),
     "desktop": lambda: stage_desktop(json.loads(PLAN.read_text())["tag"][1:]),
     "package": package, "feed": feed}[sys.argv[1]]()
