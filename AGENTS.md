# Diary project

Use English for repository files, code, and instructions. The language of diary entries follows INSTRUCTIONS.md.

## Architecture

Bitácora is a native Swift macOS app (`app/`):

- `app/Engine/`: AgentsView sync (`ArchiveSync.swift`), SQLite archive reading (`ArchiveReader.swift`), OpenRouter API client (`OpenRouterClient.swift`), and diary generation/publishing (`DiaryEngine.swift`).
- `app/Models/`: macOS Keychain credential storage (`OpenRouterKeychain.swift`), environment/scheduled runner (`DiaryEnvironment.swift`), `launchd` schedule management (`LaunchAgentManager.swift`), and app state (`DiaryStore.swift`).
- `app/Views/`: SwiftUI views for reading entries, inspecting days, and configuring OpenRouter, instructions, storage, and scheduling.

## Engineering

When concrete evidence shows that a proposed change optimizes or automates work that could be removed or simplified, use the five-step-engineering skill. Briefly flag the opportunity and suggest a simpler alternative. Keep routine edits moving.

Use temporary verification commands. Do not create or commit test files in this repository.

## Build & verification

Compile the Swift app to a temporary directory without touching `/Applications/Bitácora.app`:

```sh
./app/build.sh
```

Build the full DMG (including AgentsView) with `./app/package.sh`. Diary generation uses OpenRouter via the macOS Keychain and AgentsView (`~/.agentsview` or `~/Library/Application Support/Diary/agentsview`).
