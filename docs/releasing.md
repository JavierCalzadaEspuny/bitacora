# Release guide

The app version comes from the root [`VERSION`](../VERSION) file. Before a
release, update it to `MAJOR.MINOR.PATCH`, commit that change, and push a
matching tag such as `v0.3.3`. GitHub Actions rejects a tag that does not match
the file. The workflow builds and publishes an Apple silicon disk image. A
manual workflow run builds an artifact without publishing a release.

## Signing and notarization

Use a signed and notarized app for public distribution so Gatekeeper
can verify it. Configure these repository settings:

- Variable `APPLE_DEVELOPER_IDENTITY`: the Developer ID Application identity.
- Variable `APPLE_TEAM_ID`: the Apple Developer team identifier.
- Secret `APPLE_CERTIFICATE_P12`: base64-encoded Developer ID certificate.
- Secret `APPLE_CERTIFICATE_PASSWORD`: certificate export password.
- Secret `APPLE_KEYCHAIN_PASSWORD`: temporary CI keychain password.
- Secret `APPLE_ID`: Apple ID used for notarization.
- Secret `APPLE_APP_SPECIFIC_PASSWORD`: app-specific password for that Apple ID.

When signing and notarization credentials are configured, the workflow signs
the bundled binaries, app, and disk image, then notarizes and staples the disk
image. Without them, the build is ad-hoc signed and is not notarized. macOS may
block its first launch, and the ad-hoc identity can change between builds, so
folder permissions must not be assumed to persist across updates. Keep
credentials in GitHub Actions secrets.

## Local packaging

On an Apple silicon Mac, `./app/package.sh` builds the Bitácora engine, the pinned AgentsView
dependency, the app, and an arm64 disk image. It requires
Go 1.27.4 or later, Python 3.11 or later, PyInstaller, and Apple's command-line
developer tools. The package script reads the app version from `VERSION` and
accepts `DIARY_BUILD_NUMBER` for the build number.
