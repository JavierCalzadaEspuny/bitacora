# Command-line guide

Direct CLI use needs Python 3.11 or later with time-zone data, AgentsView, and
an authenticated provider CLI. Each provider uses its own sign-in. Both Bitácora
Python scripts use only the standard library.

Bitácora defaults to Codex and writes `YYYY-MM-DD.md` in the current directory:

```sh
python3 tools/run_diary.py
python3 tools/run_diary.py --provider claude --date 2026-11-28 --output-dir /tmp/diary-review
python3 tools/export_day.py --sync --date 2026-11-28
```

Supported providers are `codex`, `claude`, `agy` (Antigravity), and `dsh`
(DeepSeek Harness). The chosen CLI receives the selected conversations for
generation; Bitácora does not upload them to GitHub. Existing diary files are
preserved. If sync or extraction fails, or there are no conversations, Bitácora
stops before calling the provider.

To regenerate an existing entry, use `--replace`. Bitácora keeps a timestamped
backup alongside the replacement. The original remains in place if generation
or validation fails. If the backup cannot be created after replacement on macOS,
the previous entry is preserved in a temporary file and its path is reported.

An entry generated before its day ends is marked as a preview. When the daily
schedule runs after that day closes, it can replace the matching preview with a
complete entry and keeps a backup. The schedule processes the latest
completed day; changing the day boundary or time zone protects older previews
from automatic replacement.

## Date, archive, and instructions

The default interval is the latest completed midnight-to-midnight day in
Europe/Madrid. Use `--date YYYY-MM-DD` to select a date, `--day-start HH:MM` to
change the boundary, and `--timezone` with an IANA time zone to change the zone:

```sh
python3 tools/run_diary.py --day-start 07:30 --timezone America/New_York --output-dir ~/diaries
```

The CLI defaults to the standard `~/.agentsview` archive. Select another with
`--agentsview-dir PATH` or `AGENTSVIEW_DATA_DIR`. Use `--instructions-file PATH`
to supply a prompt; otherwise Bitácora uses
`~/Library/Application Support/Diary/INSTRUCTIONS.md` if present, then the
repository's `INSTRUCTIONS.md`.

`export_day.py` prints private dialogue as JSON. Without `--sync`, it reads the
archive without synchronizing. A zero source count means no conversations from
that source were imported for the selected interval.

## Models and reasoning effort

Use `--model MODEL` to pass a model name and `--effort LEVEL` to pass a
reasoning-effort level supported by that provider and model. Omit either to
use the provider's default. Codex runs with `--ignore-user-config`, so model or
provider settings stored only in the user's Codex configuration are not used.
DeepSeek Harness uses its saved account through the `deepseek-account` route;
choose a model available on that account with `--model`.

## Conversation sync and provider isolation

Bitácora runs `agentsview source sync --rescan`. When using its default
`~/Library/Application Support/Diary/agentsview` archive, Bitácora runs
AgentsView in offline mode scoped to supported conversation sources so unrelated
app containers are not scanned. If you select an existing shared
archive, a running AgentsView daemon may perform the sync instead; that daemon's
version controls the operation. The bundled version includes a compatibility
patch for DeepSeek Harness completion-gate events. A separately running,
unpatched daemon may reject those events. If rescan fails, Bitácora stops rather
than publishing an incomplete entry; inspect the archive's `debug.log`.
`AGENTSVIEW_NO_DAEMON=1` requests an offline sync, subject to AgentsView's
database lock.

The runner stages the index and one file per conversation under
`~/Library/Application Support/Diary/runs`; sessions with working directories
inside that reserved path are excluded. Codex uses `--ephemeral`; Claude Code
uses `--no-session-persistence`. Before unattended use, verify that the
provider's sessions are excluded from a separate AgentsView sync.

DeepSeek Harness runs in read-only mode with shell, web, and subagent tools
disabled. Its filesystem read tools can still read outside the staged
workspace, so this is not a filesystem sandbox. Verify its session exclusion
before scheduling it. Antigravity's working-directory metadata or session
exclusion should also be verified before unattended use.

## Daily schedule

Enable the daily schedule in the app's Settings. Bitácora checks every 15
minutes whether the day has ended in the selected time zone. Generation starts
up to 15 minutes after the boundary while the Mac is awake, or after it wakes.
Each day is attempted once automatically; a failed run can be retried manually.
Check `daily.log` and `daily-error.log` under
`~/Library/Application Support/Diary/logs` after the first scheduled run or wake.

## Verify providers before unattended use

Before scheduling a provider, run it on fictional conversations and check that
it cannot read a fictional file outside its workspace. Then synchronize a
separate AgentsView archive and verify the provider's session is absent, or
that its stored `sessions.cwd` is under the reserved Bitácora runs directory and
the exporter excludes it. Record verified providers one per line in
`~/Library/Application Support/Diary/verified-providers`. Repeat this check if
the provider's persistence or tool configuration changes.
