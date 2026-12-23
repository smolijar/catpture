from pathlib import Path
import re
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import publish
import release


class Releases(unittest.TestCase):
    def record(self, **changes):
        p = publish.allocate("a" * 40, [], "0.2.0", 5)
        r = dict(id=83, draft=False, prerelease=False, body=publish.notes(p), tag_name=p["tag"],
                 target_commitish=p["sha"])
        return dict(r, **changes)

    def test_patch_and_manual_floor(self):
        for base, expected in (("0.1.0", "v0.2.1"), ("0.3.0", "v0.3.0")):
            plan = publish.allocate("b" * 40, [self.record()], base, 5)
            self.assertEqual((plan["tag"], plan["build"]), (expected, 6))

    def test_rerun_is_idempotent(self):
        self.assertIsNone(publish.allocate("a" * 40, [self.record()], "0.2.0", 5))
        draft = self.record(draft=True)
        self.assertEqual(publish.allocate("a" * 40, [draft], "0.2.0", 5)["draft"], 83)
        with self.assertRaises(SystemExit):
            publish.allocate("b" * 40, [draft], "0.2.0", 5)

    def test_unknown_signing_keys_stop_release(self):
        previous = self.record()
        with patch.object(publish, "KEY_ID", "0" * 64), self.assertRaises(SystemExit):
            publish.allocate("b" * 40, [previous], "0.2.0", 5)

    def test_block_incomplete_draft_and_digest_mismatch(self):
        expected = {"a": "ab", "b": "cd"}
        assets = [dict(name=name, state="uploaded", digest="sha256:" + digest)
                  for name, digest in expected.items()]
        publish.validate_assets(assets, expected)
        for bad in [assets[1:], assets + [assets[1]], [assets[0], dict(assets[1], digest="sha256:ff")]]:
            with self.assertRaises(SystemExit):
                publish.validate_assets(bad, expected)

    def test_install_certificate_matches_release(self):
        cert = re.search("^certificate=(.*)$", Path("install.sh").read_text(), re.M)[1]
        self.assertRegex(cert, "^[0-9a-f]{64}$")
        self.assertEqual(cert, release.PINS["certificateSHA256"])

    def test_desktop_assets_are_mandatory_and_match_installers(self):
        self.assertEqual(len(publish.FILES), 7)
        self.assertIn(release.APPIMAGE, Path("install.sh").read_text())
        self.assertIn(release.WINDOWS, Path("install.ps1").read_text())
        self.assertTrue(set(release.DESKTOP).issubset(publish.FILES))

    def test_stage_only_valid_installers_for_this_version(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp)
            target = src / "release"
            (src / "version.txt").write_text("0.2.3\n")
            (src / release.DEB).write_bytes(b"!<arch>\ndebian-binary")
            (src / release.WINDOWS).write_bytes(b"MZ" + bytes(58) + (64).to_bytes(4,"little") + b"PE\0\0\x64\x86")
            (src / release.APPIMAGE).write_bytes(b"\x7fELF\x02" + bytes(3) + b"AI\x02" + bytes(7) + b"\x3e\0")
            def manifest():
                (src / "SHA256SUMS").write_text("".join(
                    f"{release.sha256(src / n)}  {n}\n" for n in release.DESKTOP))
            manifest()
            with self.assertRaises(SystemExit):
                release.stage_desktop("0.2.4",src,target)
            release.stage_desktop("0.2.3",src,target)
            self.assertEqual({p.name for p in target.iterdir()},set(release.DESKTOP))
            (src / release.WINDOWS).write_bytes(b"not an executable")
            with self.assertRaisesRegex(SystemExit,"Corrupt installer"):
                release.stage_desktop("0.2.3",src,target)
            manifest()
            with self.assertRaisesRegex(SystemExit,"Invalid installer format"):
                release.stage_desktop("0.2.3",src,target)

    def test_skip_obsolete_commit(self):
        env = dict(GITHUB_REPOSITORY=release.REPO, GITHUB_REF="refs/heads/main", GITHUB_SHA="a" * 40)
        with patch.dict("os.environ", env), patch.object(publish, "output", return_value="a" * 40), \
                patch.object(publish, "api", return_value={"sha": "b" * 40}):
            self.assertIsNone(publish.current_plan())

    def test_feed_binds_build_size_and_tag(self):
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            (folder / release.ZIP).write_bytes(b"app")
            url = release.download_url("0.2.0") + release.ZIP
            feed = folder / release.FEED
            xml = f"""<rss xmlns:sparkle="{release.NS[1:-1]}"><channel>
                <sparkle:bundleIdentifier>{release.IDENTIFIER}</sparkle:bundleIdentifier>
                <item><sparkle:version>5</sparkle:version>
                <sparkle:shortVersionString>0.2.0</sparkle:shortVersionString>
                <enclosure url="{url}" length="3" sparkle:edSignature="sig"/></item></channel></rss>"""
            feed.write_text(xml)
            self.assertEqual(release.check_feed(feed, "0.2.0", 5), "sig")
            for bad in [xml.replace("v0.2.0", "latest"), xml.replace('length="3"', 'length="2"'),
                        xml.replace(">5<", ">6<"), xml.replace(release.IDENTIFIER, "unknown")]:
                feed.write_text(bad)
                with self.assertRaises(SystemExit):
                    release.check_feed(feed, "0.2.0", 5)
