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
DAY_START = time(0)
PROJECT = Path(getattr(sys, "_MEIPASS", Path(__file__).resolve().parents[1]))
DATA_HOME = Path.home() / "Library/Application Support/Diary"
RUNS_DIR = DATA_HOME / "runs"
AGENTS = (
    "codex", "claude", "claude-code", "claude-ai", "antigravity",
    "antigravity-cli", "gemini", "gemini-cli", "gemini-apps",
    "deepseek-harness", "deepseek-tui",
)
ACTIVE_SOURCES = frozenset({
    "claude", "codex", "gemini", "antigravity", "antigravity-cli",
    "deepseek-harness", "deepseek-tui", "claude-ai", "gemini-apps",
})
SYNC_TIMEOUT = 600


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
    now = datetime.now(UTC)
    query_end = min(end, now)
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
         start.isoformat(), query_end.isoformat()),
    )
    threads = {}
    for key, source, fidelity, role, timestamp, text in rows:
        # SQLite rounds timestamps to milliseconds. Check the exact boundary in Python.
        stamp = datetime.fromisoformat(timestamp)
        if stamp.tzinfo is None:
            stamp = stamp.replace(tzinfo=UTC)
        if not start <= stamp < end or stamp > now or not text or not text.strip():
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
                        help="Day boundary in the selected time zone (HH:MM, default 00:00)")
    parser.add_argument("--timezone", type=parse_timezone, default=MADRID,
                        help="IANA time zone (default: Europe/Madrid)")
    parser.add_argument("--agentsview-dir", type=Path, default=Path(
        os.environ.get("AGENTSVIEW_DATA_DIR", Path.home() / ".agentsview")))


def find_agentsview_binary() -> str | None:
    bundled = os.environ.get("DIARY_AGENTSVIEW_BINARY")
    if bundled:
        return bundled if os.access(bundled, os.X_OK) else None
    return shutil.which("agentsview") or shutil.which(str(PROJECT / "data/bin/agentsview"))


def isolate_private_sources(binary: str, archive: Path, env: dict[str, str]) -> None:
    empty_dir = archive / ".empty-sources"
    (empty_dir / "data/sessions").mkdir(mode=0o700, parents=True, exist_ok=True)
    try:
        listing = subprocess.run(
            [binary, "source", "list", "--json"],
            stdin=subprocess.DEVNULL,
            capture_output=True,
            text=True,
            encoding="utf-8",
            timeout=5,
            check=False,
        )
        if listing.returncode != 0:
            raise ValueError("source discovery failed")
        payload = json.loads(listing.stdout)
        agents = payload.get("agents") if isinstance(payload, dict) else None
        if not isinstance(agents, list) or not agents or any(
            not isinstance(item, dict) or not isinstance(item.get("type"), str)
            or not isinstance(item.get("env_var"), (str, type(None))) for item in agents
        ):
            raise ValueError("invalid source list")
    except (OSError, UnicodeError, ValueError, subprocess.SubprocessError):
        raise DiaryError("Cannot discover AgentsView sources safely; sync was not started.") from None
    for item in agents:
        if item["type"] not in ACTIVE_SOURCES and item.get("env_var"):
            env[item["env_var"]] = str(empty_dir)


def sync_archive(archive: Path) -> None:
    bundled = os.environ.get("DIARY_AGENTSVIEW_BINARY")
    binary = find_agentsview_binary()
    if bundled and not binary:
        raise DiaryError("Diary's bundled AgentsView is missing or cannot be executed")
    if not binary:
        raise DiaryError("AgentsView is required to sync the archive")
    try:
        env = {**os.environ, "AGENTSVIEW_DATA_DIR": str(archive)}
        if archive.resolve() == (DATA_HOME / "agentsview").resolve():
            env["AGENTSVIEW_NO_DAEMON"] = "1"
            isolate_private_sources(binary, archive, env)
        elif bundled:
            # A shared archive may already have a daemon from another installation.
            # Avoid silently handing its database to a different AgentsView version.
            status = subprocess.run([binary, "daemon", "status"], env=env,
                                    capture_output=True, text=True, check=True, timeout=15)
            match = re.search(r"(?m)^\s*version:\s*(\S+)", status.stdout)
            if match:
                version = subprocess.run([binary, "--version"], capture_output=True,
                                         text=True, check=True, timeout=15)
                expected = re.search(r"\bv[0-9]+\.[0-9]+\.[0-9]+(?:[-+][^\s]+)?", version.stdout)
                if not expected or match.group(1) != expected.group(0):
                    raise DiaryError("The selected archive is in use by a different AgentsView version. "
                                     "Use Diary's own archive or close the other AgentsView daemon.")
        subprocess.run(
            [binary, "source", "sync", "--rescan"],
            env=env,
            stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
            check=True, timeout=SYNC_TIMEOUT,
        )
    except subprocess.TimeoutExpired:
        raise DiaryError("AgentsView sync timed out; no diary was created. Please retry.") from None
    except subprocess.CalledProcessError as error:
        raise DiaryError(
            f"AgentsView sync failed with exit code {error.returncode}. "
            f"No diary was created because conversations may be missing. "
            f"Check {archive / 'debug.log'}; if it reports an unsupported "
            f"DeepSeek event, update AgentsView and retry."
        ) from None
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
