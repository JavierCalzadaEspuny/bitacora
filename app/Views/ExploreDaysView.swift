import SwiftUI

struct ExploreDaysView: View {
    let store: DiaryStore
    @State private var selectedDay: Date
    @State private var preview: DiaryDayPreview?
    @State private var previewError: String?
    @State private var checking = false
    @State private var confirmingGeneration = false
    @State private var previewTask: Task<Void, Never>?
    @State private var now = Date()

    private let clock = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    init(store: DiaryStore) {
        self.store = store
        self._selectedDay = State(initialValue: store.latestClosedDay())
    }

    private var latestDay: Date {
        let closed = store.latestClosedDay(now: now)
        return store.diaryCalendar.date(byAdding: .day, value: 1, to: closed) ?? closed
    }

    private var latestDayEnd: Date {
        let cal = store.diaryCalendar
        return cal.date(byAdding: DateComponents(day: 1, second: -1), to: latestDay) ?? latestDay
    }

    private var dateKey: String {
        store.dateKey(for: selectedDay)
    }

    private var isLatestDay: Bool {
        dateKey >= store.dateKey(for: latestDay)
    }

    private var isInProgress: Bool {
        dateKey == store.dateKey(for: latestDay)
    }

    private var entryExists: Bool {
        store.entryExists(for: dateKey)
    }

    var body: some View {
        VStack(spacing: 0) {
            dayHeaderBar
            Divider()

            if let preview {
                previewSummaryBar(preview)
                Divider()
            }

            if let preview, !preview.sessions.isEmpty {
                List(preview.sessions) { session in
                    sessionRow(session)
                        .padding(.vertical, 4)
                }
                .listStyle(.plain)
                .accessibilityLabel("Detected conversations")
            } else {
                emptyPreview
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            Divider()
            actionBar
        }
        .onAppear {
            now = Date()
            if store.entriesLoaded {
                store.refreshEntries()
            }
        }
        .onReceive(clock) { time in
            now = time
            clampSelectedDay()
        }
        .onChange(of: selectedDay) { clearPreview() }
        .onChange(of: store.timezone) { selectionSettingsChanged() }
        .onChange(of: store.hour) { selectionSettingsChanged() }
        .onChange(of: store.minute) { selectionSettingsChanged() }
        .onChange(of: store.archive) { clearPreview() }
        .onChange(of: store.output) { clearPreview() }
        .onDisappear {
            clearPreview()
        }
        .alert(entryExists ? "Replace existing entry?" : "Generate a preview?", isPresented: $confirmingGeneration) {
            Button("Cancel", role: .cancel) { }
            if entryExists {
                Button("Replace", role: .destructive) {
                    store.generate(date: dateKey, replace: true)
                }
            } else {
                Button("Generate") {
                    store.generate(date: dateKey)
                }
            }
        } message: {
            if entryExists && isInProgress {
                Text("An entry already exists. The new entry will remain a preview until the day ends.")
            } else if entryExists {
                Text("An entry already exists for this day.")
            } else {
                Text("This day is still in progress. The daily schedule can update this preview after the day ends.")
            }
        }
    }

    private var dayHeaderBar: some View {
        HStack(spacing: 8) {
            Button("Previous Day", systemImage: "chevron.left") {
                stepDay(by: -1)
            }
            .labelStyle(.iconOnly)
            .disabled(checking || store.working)
            .help("Previous day")

            DatePicker(
                "Diary date",
                selection: $selectedDay,
                in: ...latestDayEnd,
                displayedComponents: .date
            )
            .datePickerStyle(.field)
            .labelsHidden()
            .environment(\.calendar, store.diaryCalendar)
            .environment(\.timeZone, store.diaryCalendar.timeZone)
            .disabled(checking || store.working)

            if isInProgress {
                Text("In progress")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Next Day", systemImage: "chevron.right") {
                stepDay(by: 1)
            }
            .labelStyle(.iconOnly)
            .disabled(checking || store.working || isLatestDay)
            .help("Next day")

            Spacer()

            Button(
                preview == nil ? "Check" : "Refresh",
                systemImage: "arrow.clockwise",
                action: checkDay
            )
            .disabled(checking || store.working)
            .help("Check conversations for the selected day")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private func previewSummaryBar(_ preview: DiaryDayPreview) -> some View {
        HStack(spacing: 12) {
            Text(summaryText(for: preview))
                .font(.subheadline)
                .foregroundStyle(.secondary)

            if !preview.sources.isEmpty {
                Spacer(minLength: 8)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(preview.sources.keys.sorted(), id: \.self) { sourceID in
                            if let stats = preview.sources[sourceID] {
                                Text("\(SourceDisplayNames.title(for: sourceID)) · \(stats.conversations)")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(.quaternary, in: Capsule())
                            }
                        }
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
    }

    private func sessionRow(_ session: DiaryDayPreview.Session) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: session.snippet)
                .lineLimit(2)
            HStack(spacing: 6) {
                Text(SourceDisplayNames.title(for: session.source))
                    .fontWeight(.medium)
                Text("·")
                Text("\(session.messages) messages")
                if session.partial {
                    Text("· Partial coverage")
                        .foregroundStyle(.orange)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .help(session.id)
    }

    @ViewBuilder
    private var emptyPreview: some View {
        if checking {
            ProgressView("Syncing archive and checking conversations…")
                .controlSize(.small)
                .padding()
        } else if let previewError {
            ContentUnavailableView {
                Label("Couldn't Check Conversations", systemImage: "exclamationmark.triangle")
            } description: {
                Text(previewError)
                    .lineLimit(5)
                    .help(previewError)
            } actions: {
                Button("Try Again", action: checkDay)
            }
        } else if preview != nil {
            ContentUnavailableView(
                "No Conversations Found",
                systemImage: "tray",
                description: Text("No conversations found for this day.")
            )
        } else {
            ContentUnavailableView(
                "Inspect Conversations",
                systemImage: "text.magnifyingglass",
                description: Text("Check what Bitácora detects for \(dateKey) before generating an entry.")
            )
        }
    }

    private var actionBar: some View {
        HStack(spacing: 12) {
            if entryExists {
                Label("Saved as \(dateKey).md", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Text("Day starts at \(store.formattedDayStart) · \(store.timezone)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button("Generate") {
                if entryExists || isInProgress {
                    confirmingGeneration = true
                } else {
                    store.generate(date: dateKey)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(checking || store.working || store.settingsSaving || preview?.conversations == 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.bar)
    }

    private func summaryText(for preview: DiaryDayPreview) -> String {
        let base = "\(preview.conversations) conversations · \(preview.messages) messages"
        return preview.partial == 0 ? base : "\(base) · \(preview.partial) partial"
    }

    private func stepDay(by delta: Int) {
        let cal = store.diaryCalendar
        let base = cal.startOfDay(for: selectedDay)
        guard let next = cal.date(byAdding: .day, value: delta, to: base) else { return }
        let latest = latestDay
        selectedDay = store.dateKey(for: next) > store.dateKey(for: latest) ? latest : next
    }

    private func clampSelectedDay() {
        let latest = latestDay
        if dateKey > store.dateKey(for: latest) {
            selectedDay = latest
        }
    }

    private func clearPreview() {
        previewTask?.cancel()
        previewTask = nil
        checking = false
        preview = nil
        previewError = nil
    }

    private func selectionSettingsChanged() {
        clearPreview()
        clampSelectedDay()
    }

    private func checkDay() {
        previewTask?.cancel()
        checking = true
        preview = nil
        previewError = nil
        store.refreshEntries()
        let targetDate = dateKey
        previewTask = Task {
            let result = await store.previewDay(dateKey: targetDate)
            guard !Task.isCancelled, targetDate == dateKey else { return }
            checking = false
            switch result {
            case .success(let data):
                preview = data
            case .failure(let error):
                previewError = error.localizedDescription
            }
        }
    }
}
