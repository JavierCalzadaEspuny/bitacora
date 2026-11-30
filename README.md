<p align="center">
  <img src="assets/diary-logo.png" alt="Bitácora app icon" width="128" />
</p>

<h1 align="center">Bitácora</h1>

<p align="center">Your conversations, remembered.</p>

<p align="center">
  <img src="assets/screenshot.png" alt="Bitácora macOS app showing the Entries split view" width="840" />
</p>

Bitácora turns conversations from your local AgentsView archive into a structured
Markdown diary. Pick a supported agent CLI, keep the built-in instructions or
customize them, and save entries to a folder you choose.

## Features

- **Entries reader** — Browse, filter, and read generated Markdown diaries inside the app or open them in your preferred editor.
- **Explore Days** — Inspect past days, review detected conversations and partial-coverage counts, and generate or open entries on demand.
- **Native macOS Settings (`⌘,`)** — Auto-detects installed provider CLIs and models, configures custom instructions, selects storage and archive folders, and manages the daily `launchd` schedule.
- **Multi-provider CLI engine** — Supports Codex, Claude Code, Antigravity, and DeepSeek Harness, with isolated temporary run workspaces and zero external Python dependencies.

## Install the macOS app

Install with [Homebrew](https://brew.sh/):

```sh
brew tap JavierCalzadaEspuny/bitacora https://github.com/JavierCalzadaEspuny/bitacora.git
brew trust --cask JavierCalzadaEspuny/bitacora/bitacora
brew install --cask JavierCalzadaEspuny/bitacora/bitacora
```

Open Bitácora from Applications. It requires Apple silicon and macOS 14 or later.
The app bundles its own Bitácora engine and AgentsView 0.48.0; neither Python nor
a separate AgentsView install is needed. You do need to install and sign in to
at least one provider CLI: Codex, Claude Code, Antigravity, or DeepSeek Harness.
Bitácora does not manage provider accounts or credentials.

## Quick start

1. Open **Settings** (`⌘,`), choose an installed agent CLI and diary destination, then click **Save** (`⌘S`).
2. Keep the **Default** instructions or switch to **Custom** to tailor structure and tone.
3. Click **Generate** (`⌘R`) to create the latest completed entry.
4. Read generated diaries in **Entries** (`⌘1`), or switch to **Explore Days** (`⌘2`) to inspect a past day before generating.

The daily schedule defaults to midnight and stays off until enabled in **Settings**.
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

macOS may block an unsigned or unnotarized build on first launch. See the
[release instructions](docs/releasing.md) for signing and notarization.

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
Actions to build and publish the Apple silicon archive used by the Homebrew
cask. See the [release instructions](docs/releasing.md).

## Guides

- [Command-line use, providers, and manual scheduling](docs/cli.md)
- [Default diary instructions](INSTRUCTIONS.md)
- [Release & packaging guide](docs/releasing.md)

## License

Bitácora is available under the [MIT License](LICENSE). The bundled AgentsView
license is included separately at [`app/AGENTSVIEW-LICENSE.txt`](app/AGENTSVIEW-LICENSE.txt).
