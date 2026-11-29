# Diary

Diary uses AgentsView to select one day's conversations. A single local CLI
session reads them and writes a Markdown diary using [INSTRUCTIONS.md](INSTRUCTIONS.md).
Python prepares the input, checks that the returned note has text and cites every
session, then publishes it atomically. Run logs report status and counts.

## Getting started

Clone this repository into a directory of your choice and enter it:

```sh
git clone <repository-url> diary
cd diary
```

Install [AgentsView](https://github.com/kenn-io/agentsview#installation) and at
least one supported agent CLI, then sign in to that CLI. Confirm that
`python3 --version`, `agentsview --version`, and the chosen CLI command
are available. Follow the provider's setup instructions for authentication.
Run the generation command below to create a note for the latest closed day.

## Requirements

Use Python 3.11 or later with time-zone data, AgentsView, and an authenticated
Codex, Claude Code, or Antigravity CLI. Each CLI uses its own sign-in. Both
Python scripts use only the standard library. Diary looks for AgentsView on
`PATH` and then in the repository's ignored `data/bin` directory.

## Generate or export a day

```sh
python3 tools/run_diary.py --provider codex
python3 tools/run_diary.py --provider claude --date 2026-11-28 --output-dir /tmp/diary-review
python3 tools/export_day.py --sync --date 2026-11-28
```

The runner defaults to Codex and writes `YYYY-MM-DD.md` in the current working
directory. Use `--output-dir PATH` to select another destination and
`--provider agy` for Antigravity CLI. Existing notes are preserved. If syncing or extracting fails,
or if no dialogue is found, the runner stops before calling the provider.

The provider is selected explicitly by `--provider`, with Codex as the
default. The selected CLI uses its own authentication. The scheduled provider
is the value in the LaunchAgent, independent of which sources contributed
conversations. The CLI sends the selected dialogue to its model provider for
generation. Diary does not upload dialogue to GitHub.

Diary does not expose a model selector yet. Each adapter leaves model selection
to the CLI. The Codex adapter uses `--ignore-user-config` for its restricted
execution, so a model or custom provider configured only in the user's Codex
configuration is not selected by that setting. DeepSeek is not configured as
a Diary provider. Model and third-party provider support require an explicit
integration and verification.

Both scripts default to the latest closed interval, from 05:00 inclusive to
05:00 the next day in Europe/Madrid. Use `--date YYYY-MM-DD` to recover an
older day, `--day-start HH:MM` to move the boundary, and `--timezone` to
select an IANA time zone. For example:

```sh
python3 tools/run_diary.py --day-start 07:30 --timezone America/New_York --output-dir ~/diaries
```

Use
`--agentsview-dir PATH` or `AGENTSVIEW_DATA_DIR` to select an archive.
The default is `~/Library/Application Support/Diary/agentsview`. The exporter
prints private dialogue as JSON and reads the archive without syncing when
`--sync` is omitted. A zero source count means that no dialogue from that
source was imported for the selected day.

The runner stages the index and one file per conversation in a private
temporary directory under `~/Library/Application Support/Diary/runs`.
AgentsView sessions whose working directories are under that reserved
directory are excluded. Codex runs with `--ephemeral`. Claude Code runs
with `--no-session-persistence`. Verify Antigravity's working-directory
metadata or absence from an isolated archive before scheduling it.

## Daily schedule on macOS

Use [the LaunchAgent template](launchd/com.diary.daily.plist). Substitute
`__PYTHON__` with the absolute path to Python 3.11 or later, `__PROJECT__`
with the checkout path, `__DIARY_HOME__` with the Diary application support
directory, `__OUTPUT_DIR__` with the destination for notes, and `__PATH__`
with the search path containing the selected CLI
and any runtime it needs. Create the Diary `logs` directory before loading
the plist. Install the rendered file as
`~/Library/LaunchAgents/com.diary.daily.plist`.

Choose the provider, `--day-start`, `--timezone`, and `--output-dir` in the
LaunchAgent arguments. Set `StartCalendarInterval`'s `Hour` and `Minute`
to the same time as `--day-start`. LaunchAgent uses the Mac's local time,
so set `--timezone` to the Mac's time zone for the schedule to match the
diary boundary. The template uses 05:00 and Europe/Madrid as examples.

A calendar event missed during sleep runs
on wake. `RunAtLoad` checks the latest closed day after login at or after the
cutoff. LaunchAgent checks before the cutoff wait for the next event.

Before adding a provider to the schedule, test it on fictional dialogue
from the reserved directory and confirm it cannot read a fictional file
outside its workspace. After the test, sync a separate AgentsView
archive and check that the test session is absent or that its stored
`sessions.cwd` places it under the reserved directory and the exporter
excludes it. Record providers that pass as one name per line in
`~/Library/Application Support/Diary/verified-providers`. Repeat the test
if the provider's session persistence or tool configuration changes.

To switch to a verified provider, edit the value after `--provider`, then
reload the LaunchAgent. A first installation requires only `bootstrap`.

```sh
launchctl bootout "gui/$(id -u)/com.diary.daily"
launchctl bootstrap "gui/$(id -u)" "$HOME/Library/LaunchAgents/com.diary.daily.plist"
launchctl print "gui/$(id -u)/com.diary.daily"
```

Check `daily.log` and `daily-error.log` in the Diary logs directory after
the first 05:00 trigger or wake.
