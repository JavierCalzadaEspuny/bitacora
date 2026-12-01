<p align="center">
  <img src="assets/diary-logo.png" alt="Bitácora app icon" width="128" />
</p>

<h1 align="center">Bitácora</h1>

<p align="center">Your conversations, remembered.</p>

<p align="center">
  <a href="https://github.com/JavierCalzadaEspuny/bitacora/releases/latest/download/bitacora-macos-arm64.dmg">
    <img src="https://img.shields.io/badge/Download_for_macOS-Apple_Silicon_(.dmg)-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download Bitácora for macOS (Apple Silicon .dmg)" />
  </a>
</p>

<p align="center">
  <img src="assets/screenshot.png" alt="Bitácora macOS app showing the Entries split view" width="840" />
</p>

Bitácora turns conversations from your local AgentsView archive into a structured
Markdown diary. Pick a supported agent CLI, keep the built-in instructions or
customize them, and save entries to a folder you choose.

## Features

- **Entries reader** — Browse, filter, and read generated Markdown diaries inside the app or open them in your preferred editor.
- **Days** — Inspect past days or the day in progress, review detected conversations and partial coverage, and generate entries on demand.
- **Native macOS Settings (`⌘,`)** — Auto-detects installed provider CLIs and models, configures custom instructions, selects storage and archive folders, and manages the daily `launchd` schedule.
- **Multi-provider CLI engine** — Supports Codex, Claude Code, Antigravity, and DeepSeek Harness, with isolated temporary run workspaces and zero external Python dependencies.

## Install the macOS app

**[Download Bitácora for macOS (Apple Silicon `.dmg`)](https://github.com/JavierCalzadaEspuny/bitacora/releases/latest/download/bitacora-macos-arm64.dmg)**

1. Open `bitacora-macos-arm64.dmg` and drag **Bitácora** into **Applications**.
2. Open **Bitácora** from **Applications** or Spotlight (do not run it directly from the mounted disk image so macOS saves your folder permissions and daily schedule). It requires Apple silicon and macOS 14 or later.
3. If macOS blocks an unnotarized build on first launch, click **Done**, open **System Settings → Privacy & Security**, and choose **Open Anyway**.

The app bundles its own Bitácora engine and AgentsView 0.48.0; neither Python nor
a separate AgentsView install is needed. You do need to install and sign in to
at least one provider CLI: Codex, Claude Code, Antigravity, or DeepSeek Harness.
Bitácora does not manage provider accounts or credentials.

## Quick start

1. Open **Settings** (`⌘,`), choose an installed agent CLI and diary destination, then click **Save** (`⌘S`).
2. Keep the **Default** instructions or switch to **Custom** to tailor structure and tone.
3. Use **Generate Latest Entry** (`⌘R`) in the Bitácora menu to create the latest completed entry.
4. Read generated diaries in **Entries** (`⌘1`), or switch to **Days** (`⌘2`) to inspect a day before generating.

The daily schedule defaults to midnight and stays off until enabled in **Settings**.
It checks the selected time zone every 15 minutes and runs after the day ends.
Before enabling it, [verify the selected provider](docs/cli.md#verify-providers-before-unattended-use).
Bitácora stores its own conversation archive in
`~/Library/Application Support/Diary/agentsview`; an existing AgentsView archive
can be selected under **Storage & Archive** in **Settings**.

Once Bitácora is in Applications, open it once so Spotlight can index it
(**⌘Space** → “Bitácora”), or launch it from Terminal with `open -a Bitácora`.

## Privacy & data handling

Bitácora stores settings, custom instructions, and run logs under
`~/Library/Application Support/Diary`. Conversation text selected for an entry
is sent only to the provider CLI you choose for generation. Bitácora does not
upload conversation data to GitHub. For provider-specific isolation details and
manual CLI use, see the [CLI guide](docs/cli.md).

## Build from source

To build the self-contained macOS app on an Apple silicon Mac, install Go 1.27.4
or later, Python 3.11 or later, PyInstaller, and Apple's command-line developer
tools, then run:

```sh
python3 -m venv build/packager-venv
build/packager-venv/bin/python -m pip install 'pyinstaller>=6,<7'
PYTHON=build/packager-venv/bin/python ./app/package.sh
open "build/Bitácora.app"
```

For UI development, `./app/build.sh` builds an unbundled app that uses the
source checkout, system Python, and an AgentsView binary already on your Mac.

Bitácora's version is kept in [`VERSION`](VERSION). Release tags use the format
`vMAJOR.MINOR.PATCH` and must match `VERSION`; pushing a tag triggers GitHub
Actions to build and publish the Apple silicon disk image. See the [release instructions](docs/releasing.md).

## Guides

- [Command-line use and providers](docs/cli.md)
- [Default diary instructions](INSTRUCTIONS.md)
- [Release & packaging guide](docs/releasing.md)

## License

Bitácora is available under the [MIT License](LICENSE). The bundled AgentsView
license is included separately at [`app/AGENTSVIEW-LICENSE.txt`](app/AGENTSVIEW-LICENSE.txt).
