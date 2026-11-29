"""Export one diary day's dialogue from a local AgentsView archive."""

import argparse
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
from contextlib import closing
from datetime import UTC, date, datetime, time, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo, ZoneInfoNotFoundError

MADRID = ZoneInfo("Europe/Madrid")
DAY_START = time(5)
PROJECT = Path(__file__).resolve().parents[1]
DATA_HOME = Path.home() / "Library/Application Support/Diary"
RUNS_DIR = DATA_HOME / "runs"
AGENTS = (
    "codex", "claude", "claude-code", "claude-ai", "antigravity",
    "antigravity-cli", "gemini", "gemini-cli", "gemini-apps",
)


class DiaryError(Exception):
    """An operational failure safe to report without exposing dialogue."""


def parse_day_start(value: str) -> time:
    if not re.fullmatch(r"(?:[01][0-9]|2[0-3]):[0-5][0-9]", value):
        raise argparse.ArgumentTypeError("expected a local time in HH:MM format")
    return time.fromisoformat(value)


def parse_timezone(value: str) -> ZoneInfo:
    try:
        return ZoneInfo(value)
    except (ZoneInfoNotFoundError, ValueError):
        raise argparse.ArgumentTypeError("expected an IANA time zone, such as Europe/Madrid") from None


def day_boundary(day: date, day_start: time, timezone: ZoneInfo = MADRID) -> datetime:
    return datetime.combine(day, day_start, timezone).astimezone(UTC)


def latest_closed_day(now: datetime, day_start: time = DAY_START,
                      timezone: ZoneInfo = MADRID) -> date:
    local = now.astimezone(timezone)
    today = local.date()
    active_day = today - timedelta(days=local.astimezone(UTC) < day_boundary(today, day_start, timezone))
    return active_day - timedelta(days=1)


def collect(db: sqlite3.Connection, day: date, day_start: time = DAY_START,
            timezone: ZoneInfo = MADRID) -> list[dict]:
    start = day_boundary(day, day_start, timezone)
    end = day_boundary(day + timedelta(days=1), day_start, timezone)
    providers = ", ".join("?" for _ in AGENTS)
    reserved_paths = {str(RUNS_DIR), str(RUNS_DIR.resolve())}
    exclude = " AND ".join(
        "COALESCE(s.cwd, '') != ? AND substr(COALESCE(s.cwd, ''), 1, length(?)) != ?"
        for _ in reserved_paths
    )
    rows = db.execute(
        f"""
        SELECT s.id, s.agent, s.transcript_fidelity, m.role, m.timestamp,
               COALESCE(m.dialogue_text, CASE WHEN NOT m.has_tool_use THEN m.content END)
        FROM sessions s JOIN messages m ON s.id = m.session_id
        WHERE s.agent IN ({providers}) AND s.deleted_at IS NULL
          AND {exclude}
          AND COALESCE(m.is_system, 0) = 0 AND m.role IN ('user', 'assistant')
          AND julianday(m.timestamp) >= julianday(?) AND julianday(m.timestamp) <= julianday(?)
        ORDER BY s.agent, s.id, m.ordinal
        """,
        (*AGENTS, *(value for path in reserved_paths for value in (path, path + "/", path + "/")),
         start.isoformat(), end.isoformat()),
    )
    threads = {}
    for key, source, fidelity, role, timestamp, text in rows:
        # SQLite rounds timestamps to milliseconds. Check the exact boundary in Python.
        stamp = datetime.fromisoformat(timestamp)
        if stamp.tzinfo is None:
            stamp = stamp.replace(tzinfo=UTC)
        if not start <= stamp < end or not text or not text.strip():
            continue
        thread = threads.setdefault(key, {
            "id": key, "source": source,
            "coverage": "partial" if fidelity in {"summary", "partial"} else "indexed",
            "messages": [],
        })
        thread["messages"].append({"role": role, "text": text})
    return list(threads.values())


def add_selection_arguments(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--date", type=date.fromisoformat, help="Diary date (YYYY-MM-DD)")
    parser.add_argument("--day-start", type=parse_day_start, default=DAY_START,
                        help="Day boundary in the selected time zone (HH:MM, default 05:00)")
    parser.add_argument("--timezone", type=parse_timezone, default=MADRID,
                        help="IANA time zone (default: Europe/Madrid)")
    parser.add_argument("--agentsview-dir", type=Path, default=Path(
        os.environ.get("AGENTSVIEW_DATA_DIR", DATA_HOME / "agentsview")))


def sync_archive(archive: Path) -> None:
    binary = shutil.which("agentsview")
    if not binary:
        binary = shutil.which(str(PROJECT / "data/bin/agentsview"))
    if not binary:
        raise DiaryError("AgentsView is required to sync the archive")
    try:
        subprocess.run(
            [binary, "source", "sync"],
            env={**os.environ, "AGENTSVIEW_NO_DAEMON": "1",
                 "AGENTSVIEW_DATA_DIR": str(archive)},
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            check=True,
        )
    except subprocess.CalledProcessError as error:
        raise DiaryError(f"AgentsView sync failed with exit code {error.returncode}") from None
    except OSError:
        raise DiaryError("Could not start AgentsView sync") from None


def export_day(archive: Path, day: date, day_start: time, *, sync: bool,
               timezone: ZoneInfo = MADRID) -> dict:
    archive = archive.expanduser().resolve()
    if sync:
        sync_archive(archive)
    database = archive / "sessions.db"
    if not database.is_file():
        raise DiaryError("AgentsView archive missing. Run with --sync first.")
    try:
        with closing(sqlite3.connect(database.as_uri() + "?mode=ro", uri=True)) as db:
            threads = collect(db, day, day_start, timezone)
    except (sqlite3.Error, ValueError):
        raise DiaryError("Cannot read AgentsView archive") from None
    coverage = {source: 0 for source in AGENTS}
    for thread in threads:
        coverage[thread["source"]] += 1
    return {"date": str(day), "day_start": day_start.isoformat(timespec="minutes"),
            "timezone": timezone.key, "coverage": coverage, "conversations": threads}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    add_selection_arguments(parser)
    parser.add_argument("--sync", action="store_true", help="Sync AgentsView before reading")
    args = parser.parse_args()
    day = args.date or latest_closed_day(datetime.now(UTC), args.day_start, args.timezone)
    try:
        result = export_day(args.agentsview_dir, day, args.day_start, sync=args.sync,
                            timezone=args.timezone)
    except DiaryError as error:
        parser.exit(1, f"{error}\n")
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
