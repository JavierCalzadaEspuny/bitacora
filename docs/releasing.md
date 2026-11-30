# Release guide

The app version comes from the root [`VERSION`](../VERSION) file. Before a
release, update it to `MAJOR.MINOR.PATCH`, commit that change, and push a
matching tag such as `v0.2.0`. GitHub Actions rejects a tag that does not match
the file. The workflow builds and publishes the Apple silicon ZIP used by the Homebrew cask. A
manual workflow run builds an artifact but
does not publish a release.

The tap lives in this repository. The cask follows the latest GitHub Release
and uses a stable asset name. To update an installed copy, run
`brew upgrade --cask --greedy JavierCalzadaEspuny/bitacora/bitacora`.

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

The workflow signs the app, submits its ZIP for notarization, and staples
Apple's response to the app before rebuilding the ZIP. Keep credentials in GitHub Actions secrets; do
not add them to the repository.

## Local packaging

On an Apple silicon Mac, `./app/package.sh` builds the Bitácora engine, the pinned AgentsView
dependency, the app, and an arm64 ZIP. It requires
Go 1.27.4 or later, Python 3.11 or later, PyInstaller, and Apple's command-line
developer tools. The package script reads the app version from `VERSION` and
accepts `DIARY_BUILD_NUMBER` for the build number.
