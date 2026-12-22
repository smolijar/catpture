# Distribution

[CI and release](https://github.com/smolijar/catpture/actions/workflows/ci.yml) tests branch pushes and pull requests. The release job runs only for a successful push or manual run on the upstream `main` branch. It checks out the same commit, skips superseded commits and serializes publication. Pull requests also compile a universal app without signing credentials.

## Versioning and publication

The first release takes its version and build from [Info.plist](../Resources/Info.plist). Each subsequent release increments the latest patch and build number, using the checked-in values as lower bounds. To start a new minor release, raise `CFBundleShortVersionString` on main. The generated numbers live in the packaged app. CI doesn't write a version commit.

The publisher checks the app, both architectures, ZIP, disk image, Sparkle signatures and installer before uploading a draft. It compares all four GitHub asset digests to the local files before making the release public. The tag points to the tested commit. A published commit is skipped on retry. A failed upload can be retried on the same commit. Inspect a conflicting draft before removing it or publishing another build.

| Download | Purpose |
| --- | --- |
| `Catpture-macos-universal.dmg` | Drag the app into Applications |
| `Catpture-macos-universal.app.zip` | Terminal installer and Sparkle updates |
| `appcast.xml` | Signed update feed pointing at a versioned ZIP |
| `SHA256SUMS` | SHA-256 digests of the other files |

The installer resolves one release tag, verifies the ZIP checksum, app ID, version, code signature and certificate for each architecture, then replaces the app. It rolls back if the replacement fails. To install into a writable personal folder, run `sh install.sh --dir "$HOME/Applications"` from the checkout. It never requests administrator access or changes security settings.

## Signing and updates

This is a self-signed preview. Gatekeeper can require user approval. The persistent release identity helps macOS recognize later versions for screen recording permission. Switching from a local development build may require a new grant. Always test upgrades with an existing permission grant on a separate Mac.

The release job uses GitHub's built-in token with `contents: write`. Only the signing steps receive the corresponding [Actions secrets](https://github.com/smolijar/catpture/settings/secrets/actions).

| Repository secret | Value |
| --- | --- |
| `MACOS_CERTIFICATE_BASE64` | Base64-encoded password-protected PKCS#12 release identity including its private key |
| `MACOS_CERTIFICATE_PASSWORD` | PKCS#12 password |
| `SPARKLE_PRIVATE_KEY` | Base64-encoded Ed25519 seed in [Sparkle's export format](https://sparkle-project.org/documentation/) |

Back up these credentials separately from the repository. Never paste them into workflow files, commits, issues or logs. The CI keychain is temporary. [Release.json](../Resources/Release.json) contains the public certificate fingerprint and update verification key. The installer also pins the certificate. Changing either identity requires a planned migration for existing installations. A mismatch fails publication.

The updater checks a [signed feed](https://github.com/smolijar/catpture/releases/latest/download/appcast.xml) and verifies the archive before extraction. It offers scheduled updates through the menu bar without interrupting capture. Sparkle and its license are bundled only in distribution builds. [Sparkle source and releases](https://github.com/sparkle-project/Sparkle)

## Local checks

Run these from the project root on macOS. The universal preview downloads a checksum-pinned Sparkle distribution, uses ad hoc signing, and leaves `dist/Catpture.app` alone.

```sh
make test
python3 -m unittest discover -s Scripts/tests -v
./Scripts/build-app --distribution 0.0.0 1
python3 Scripts/release.py smoke
```

To validate a published download, place all four assets from one version in a folder and run `shasum -a 256 -c SHA256SUMS` there. The installer performs its own certificate check. For end-to-end testing, install an earlier release on a test Mac, grant screen access, use **Check for Updates…**, accept the update and verify the new version, shortcut, screen access and history after relaunch.
