import AppKit
import SwiftUI

struct EntriesView: View {
    let store: DiaryStore
    @Environment(\.openSettings) private var openSettings
    @State private var selectedEntryID: DiaryEntry.ID?
    @State private var searchText = ""
    @State private var markdownContent = ""
    @State private var loadError: String?

    private var filteredEntries: [DiaryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.entries }
        return store.entries.filter {
            $0.id.localizedStandardContains(query) || $0.displayTitle.localizedStandardContains(query)
        }
    }

    private var selectedEntry: DiaryEntry? {
        guard let selectedEntryID else { return filteredEntries.first }
        return store.entries.first { $0.id == selectedEntryID } ?? filteredEntries.first
    }

    var body: some View {
        Group {
            if store.entries.isEmpty && !store.loadingEntries {
                ContentUnavailableView {
                    Label("No Diary Entries Yet", systemImage: "book.closed")
                } description: {
                    if store.provider.isEmpty {
                        Text("Choose an agent in Settings to start generating Markdown diaries in \((store.output as NSString).abbreviatingWithTildeInPath).")
                    } else {
                        Text("Generated Markdown diaries saved in \((store.output as NSString).abbreviatingWithTildeInPath) will appear here.")
                    }
                } actions: {
                    if store.provider.isEmpty {
                        Button("Open Settings") {
                            openSettings()
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button("Generate Latest Entry") {
                            store.generate()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(store.working)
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
            store.refreshEntries()
            if selectedEntryID == nil {
                selectedEntryID = store.entries.first?.id
            }
        }
        .onChange(of: store.entries) {
            if selectedEntryID == nil || !store.entries.contains(where: { $0.id == selectedEntryID }) {
                selectedEntryID = store.entries.first?.id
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
                        Text("\(entry.weekdaySubtitle) · \(entry.id).md")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                        MarkdownDocumentView(source: markdownContent)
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

private struct MarkdownDocumentView: View {
    let source: String

    private var blocks: [MarkdownBlock] {
        var result: [MarkdownBlock] = []
        let lines = source.components(separatedBy: .newlines)
        var paragraphBuffer: [String] = []
        var codeBuffer: [String] = []
        var inCodeFence = false

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = paragraphBuffer.joined(separator: "\n")
            result.append(MarkdownBlock(id: result.count, kind: .paragraph(joined)))
            paragraphBuffer.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCodeFence {
                    result.append(MarkdownBlock(id: result.count, kind: .codeBlock(codeBuffer.joined(separator: "\n"))))
                    codeBuffer.removeAll()
                    inCodeFence = false
                } else {
                    flushParagraph()
                    inCodeFence = true
                }
                continue
            }
            if inCodeFence {
                codeBuffer.append(line)
                continue
            }

            if trimmed.isEmpty {
                flushParagraph()
            } else if let (level, heading) = parseHeading(trimmed) {
                flushParagraph()
                result.append(MarkdownBlock(id: result.count, kind: .heading(level, heading)))
            } else if trimmed == "---" || trimmed == "***" {
                flushParagraph()
                result.append(MarkdownBlock(id: result.count, kind: .divider))
            } else if trimmed.hasPrefix("> ") {
                flushParagraph()
                result.append(MarkdownBlock(id: result.count, kind: .quote(String(trimmed.dropFirst(2)))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                flushParagraph()
                result.append(MarkdownBlock(id: result.count, kind: .bullet(String(trimmed.dropFirst(2)))))
            } else if let (marker, body) = parseOrderedListItem(trimmed) {
                flushParagraph()
                result.append(MarkdownBlock(id: result.count, kind: .ordered(marker, body)))
            } else {
                paragraphBuffer.append(line)
            }
        }
        if inCodeFence {
            result.append(MarkdownBlock(id: result.count, kind: .codeBlock(codeBuffer.joined(separator: "\n"))))
        }
        flushParagraph()
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(blocks) { block in
                switch block.kind {
                case .heading(let level, let text):
                    inlineMarkdown(text)
                        .font(level == 1 ? .title.bold() : level == 2 ? .title2.bold() : level == 3 ? .title3.bold() : .headline)
                        .padding(.top, level == 1 ? 4 : 8)
                case .bullet(let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•")
                            .foregroundStyle(.secondary)
                        inlineMarkdown(text)
                            .lineSpacing(4)
                    }
                    .padding(.leading, 8)
                case .ordered(let marker, let text):
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(marker)
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                        inlineMarkdown(text)
                            .lineSpacing(4)
                    }
                    .padding(.leading, 8)
                case .quote(let text):
                    HStack(alignment: .top, spacing: 10) {
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(.tertiary)
                            .frame(width: 3)
                        inlineMarkdown(text)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4)
                    }
                    .padding(.vertical, 2)
                case .codeBlock(let code):
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(verbatim: code)
                            .font(.system(.callout, design: .monospaced))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(12)
                    .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))
                case .paragraph(let text):
                    inlineMarkdown(text)
                        .lineSpacing(4)
                case .divider:
                    Divider()
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private func parseHeading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix { $0 == "#" }
        guard (1...6).contains(hashes.count) else { return nil }
        let rest = line.dropFirst(hashes.count)
        guard rest.first == " " else { return nil }
        return (hashes.count, String(rest.dropFirst()))
    }

    private func parseOrderedListItem(_ line: String) -> (String, String)? {
        guard let dotIndex = line.firstIndex(of: ".") else { return nil }
        let prefix = line[..<dotIndex]
        guard !prefix.isEmpty, prefix.allSatisfy(\.isNumber) else { return nil }
        let afterDot = line.index(after: dotIndex)
        guard afterDot < line.endIndex, line[afterDot] == " " else { return nil }
        let body = String(line[line.index(after: afterDot)...])
        return ("\(prefix).", body)
    }

    private func inlineMarkdown(_ text: String) -> Text {
        if let attributed = try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        ) {
            return Text(attributed)
        }
        return Text(verbatim: text)
    }
}

private struct MarkdownBlock: Identifiable {
    enum Kind {
        case heading(Int, String)
        case bullet(String)
        case ordered(String, String)
        case quote(String)
        case codeBlock(String)
        case paragraph(String)
        case divider
    }

    let id: Int
    let kind: Kind
}
