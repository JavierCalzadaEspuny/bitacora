import SwiftUI

struct MainView: View {
    let store: DiaryStore
    @Binding var selectedSection: AppSection
    @Environment(\.openSettings) private var openSettings
    @Environment(\.scenePhase) private var scenePhase
    @State private var dismissedFailure: LastRunRecord?

    private var statusSubtitle: String {
        let scheduleLabel = store.scheduled ? "Daily \(store.formattedDayStart)" : "Manual"
        let modelLabel = store.isConfigured ? store.modelShortName : "Setup needed"
        return "\(scheduleLabel) · \(modelLabel)"
    }

    var body: some View {
        VStack(spacing: 0) {
            StatusBannerView(
                working: store.working,
                workingMessage: store.workingMessage,
                notice: store.notice,
                onDismiss: { store.notice = nil }
            )

            if !store.working, store.notice == nil, let record = store.lastRun,
               record.isFailed, record != dismissedFailure {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                    Text(record.configurationFailed ? "Check your settings" : (record.scheduled == true ? "Daily generation failed" : "Last generation failed"))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Spacer()
                    if let date = record.retryDate,
                       date <= store.dateKey(for: store.latestClosedDay()) {
                        Button("Try Again") { store.retryScheduled(date: date) }
                            .disabled(store.settingsSaving)
                    }
                    Button(record.configurationFailed ? "Open Settings" : "Details") { openSettings() }
                    Button("Dismiss", systemImage: "xmark") { dismissedFailure = record }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial)
                .overlay(alignment: .bottom) { Divider() }
            } else if !store.working, store.notice == nil, store.scheduled, !store.isConfigured {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(Color.accentColor)
                    Text("OpenRouter setup required for the daily schedule")
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                    Spacer()
                    Button("Open Settings") { openSettings() }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.regularMaterial)
                .overlay(alignment: .bottom) { Divider() }
            }

            sectionContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle("Bitácora")
        .navigationSubtitle(statusSubtitle)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Section", selection: $selectedSection) {
                    ForEach(AppSection.allCases) { section in
                        Text(section.title).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            ToolbarItem(placement: .primaryAction) {
                Button("Open Folder", systemImage: "folder") {
                    store.openDiariesFolder()
                }
                .labelStyle(.iconOnly)
                .help("Open diary destination folder (⌘O)")
            }

            ToolbarItem(placement: .primaryAction) {
                Button("Settings", systemImage: "gearshape") {
                    openSettings()
                }
                .labelStyle(.iconOnly)
                .help("Settings (⌘,)")
            }
        }
        .frame(minWidth: 680, minHeight: 500)
        .task {
            store.refreshLastRun()
            store.refreshKeychainStatus()
            await store.loadEntries()
        }
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                store.refreshLastRun()
                store.refreshKeychainStatus()
            }
        }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .entries:
            EntriesView(store: store)
        case .explore:
            ExploreDaysView(store: store)
        }
    }
}
