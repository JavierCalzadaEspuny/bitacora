<p align="center">
  <img src="assets/diary-logo.png" alt="Bitácora app icon" width="128" />
</p>

<h1 align="center">Bitácora</h1>

<p align="center">Your conversations, remembered.</p>

Bitácora turns conversations from your local AgentsView archive into a Markdown
diary. Choose a supported agent CLI, keep the default instructions or edit
them, and save entries to a folder you choose.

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

On first launch, select a provider and diary destination, then choose **Save**.
The **Default** instructions are ready to use. **Generate now** creates an
entry with the current form values; **Save** applies settings to the automatic
schedule. The default schedule is midnight in Europe/Madrid and is off until
enabled. Bitácora keeps its conversation archive in
`~/Library/Application Support/Diary/agentsview`; an existing AgentsView
archive can be selected in **Advanced…**.

Once Bitácora is in Applications, open it once. Spotlight can then find it with
**⌘Space** → “Bitácora”. From Terminal, launch it with `open -a Bitácora`.

Bitácora stores settings, custom instructions, and run logs under
`~/Library/Application Support/Diary`. Conversation text selected for an entry
is sent to the provider CLI you choose for generation. Bitácora does not upload
conversation data to GitHub. For provider-specific data handling and manual
CLI use, see [CLI guide](docs/cli.md).

macOS may block an unsigned or unnotarized build on first launch. See the
[release instructions](docs/releasing.md) for signing and notarization.

## Build from source

The repository download contains source code. To build the app locally, clone
the repository on an Apple silicon Mac, then install Go 1.27.4 or later, Python 3.11
or later, PyInstaller, and Apple's command-line developer tools. From the
checkout, run:

```sh
python3 -m venv build/packager-venv
build/packager-venv/bin/python -m pip install 'pyinstaller>=6,<7'
PYTHON=build/packager-venv/bin/python ./app/package.sh
open "build/Bitácora.app"
```

For UI development, `./app/build.sh` creates an unbundled app that uses the
source checkout, system Python, and an AgentsView binary already on your Mac.
To make that development build searchable in Spotlight, move
`build/Bitácora.app` into Applications and open it once.

Bitácora's version is kept in [`VERSION`](VERSION). A release tag must match it,
using the format `vMAJOR.MINOR.PATCH`; GitHub Actions builds and publishes the Apple
silicon archive used by the Homebrew cask. See
[release instructions](docs/releasing.md).

## Other guides

- [Command-line use, providers, and manual scheduling](docs/cli.md)
- [Default diary instructions](INSTRUCTIONS.md)

## License

Bitácora is available under the [MIT License](LICENSE). The bundled AgentsView
license is included separately at [`app/AGENTSVIEW-LICENSE.txt`](app/AGENTSVIEW-LICENSE.txt).
