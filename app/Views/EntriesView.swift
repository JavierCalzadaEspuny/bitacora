import AppKit
import SwiftUI

struct EntriesView: View {
    let store: DiaryStore
    @Environment(\.openSettings) private var openSettings
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedEntryID: DiaryEntry.ID?
    @State private var searchText = ""
    @State private var markdownContent = ""
    @State private var loadError: String?

    private var isPreview: Bool {
        markdownContent.hasPrefix("<!-- bitacora: provisional v1 ")
            && (markdownContent.split(separator: "\n", maxSplits: 1).first?.hasSuffix(" -->") ?? false)
    }

    private var displayedContent: String {
        guard isPreview, let newline = markdownContent.firstIndex(of: "\n") else { return markdownContent }
        return String(markdownContent[markdownContent.index(after: newline)...])
    }

    private var filteredEntries: [DiaryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.entries }
        return store.entries.filter {
            $0.id.localizedStandardContains(query) || $0.displayTitle.localizedStandardContains(query)
        }
    }

    private var selectedEntry: DiaryEntry? {
        guard let selectedEntryID else { return filteredEntries.first }
        return filteredEntries.first { $0.id == selectedEntryID } ?? filteredEntries.first
    }

    var body: some View {
        Group {
            if let error = store.entriesError, !store.loadingEntries {
                ContentUnavailableView {
                    Label("Could Not Read Diaries", systemImage: "exclamationmark.triangle")
                } description: {
                    Text("\((store.output as NSString).abbreviatingWithTildeInPath): \(error)")
                } actions: {
                    Button("Try Again") { store.refreshEntries() }
                    Button("Open Settings") { openSettings() }
                }
            } else if !store.entriesLoaded && store.entries.isEmpty {
                ProgressView("Loading entries…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.entries.isEmpty && !store.loadingEntries {
                ContentUnavailableView {
                    Label("No Diary Entries Yet", systemImage: "book.closed")
                } description: {
                    if !store.isConfigured {
                        Text("Connect OpenRouter and choose a model in Settings to start generating Markdown diaries in \((store.output as NSString).abbreviatingWithTildeInPath).")
                    } else {
                        Text("Generated Markdown diaries saved in \((store.output as NSString).abbreviatingWithTildeInPath) will appear here.")
                    }
                } actions: {
                    if !store.isConfigured {
                        Button("Open Settings") {
                            openSettings()
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button("Generate Latest Entry") {
                            store.generate()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.working || store.settingsSaving)
                    }
                }
            } else {
                HSplitView {
                    entriesListPane
                        .frame(minWidth: 200, idealWidth: 230, maxWidth: 300)
                    entryReaderPane
                        .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear {
            if store.entriesLoaded {
                store.refreshEntries()
            }
            if selectedEntryID == nil {
                selectedEntryID = store.entries.first?.id
            }
        }
        .onChange(of: filteredEntries) {
            if selectedEntryID == nil || !filteredEntries.contains(where: { $0.id == selectedEntryID }) {
                selectedEntryID = filteredEntries.first?.id
            }
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                store.refreshEntries()
            }
        }
    }

    private var entriesListPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField(
                    store.entries.isEmpty ? "Filter by date…" : "Filter \(store.entries.count) entries…",
                    text: $searchText
                )
                    .textFieldStyle(.plain)
                    .onExitCommand {
                        if !searchText.isEmpty { searchText = "" }
                    }
                if !searchText.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") {
                        searchText = ""
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }
            .padding(8)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            .padding(10)

            Divider()

            if filteredEntries.isEmpty {
                ContentUnavailableView.search(text: searchText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(filteredEntries, selection: $selectedEntryID) { entry in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.displayTitle)
                            .font(.body.weight(.medium))
                        HStack {
                            Text(entry.weekdaySubtitle)
                            Spacer()
                            Text(entry.formattedSize)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 3)
                    .tag(entry.id)
                    .contextMenu {
                        Button("Open in Editor") {
                            NSWorkspace.shared.open(entry.url)
                        }
                        Button("Reveal in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([entry.url])
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private var entryReaderPane: some View {
        if let entry = selectedEntry {
            VStack(spacing: 0) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.displayTitle)
                            .font(.title3.bold())
                        Text(([entry.weekdaySubtitle] + (isPreview ? ["Preview"] : []) + (entry.modifiedAt.map {
                            ["Updated \($0.formatted(.dateTime.month(.abbreviated).day().hour().minute().locale(Locale(identifier: "en_US"))))"]
                        } ?? [])).joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("Open in Editor", systemImage: "arrow.up.forward.app") {
                        NSWorkspace.shared.open(entry.url)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)

                Divider()

                if let loadError {
                    ContentUnavailableView {
                        Label("Unable to Read Entry", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(loadError)
                    }
                } else {
                    ScrollView {
                        Text(verbatim: displayedContent)
                            .lineSpacing(4)
                            .frame(maxWidth: 740, alignment: .leading)
                            .padding(24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .textSelection(.enabled)
                }
            }
            .task(id: entry) {
                loadError = nil
                let fileURL = entry.url
                let result: Result<String, Error> = await Task.detached(priority: .userInitiated) {
                    Result { try String(contentsOf: fileURL, encoding: .utf8) }
                }.value
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let text):
                    markdownContent = text
                case .failure(let error):
                    markdownContent = ""
                    loadError = error.localizedDescription
                }
            }
        } else {
            ContentUnavailableView(
                "Select an Entry",
                systemImage: "doc.text",
                description: Text("Choose a diary from the list to read it here.")
            )
        }
    }
}
