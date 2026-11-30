import SwiftUI

struct MainView: View {
    let store: DiaryStore
    @Binding var selectedSection: AppSection
    @Binding var appearance: AppAppearance
    @Environment(\.openSettings) private var openSettings

    private var statusSubtitle: String {
        var parts: [String] = [
            store.scheduled ? "Daily \(store.formattedDayStart)" : "Manual"
        ]
        if let provider = store.selectedProvider {
            parts.append(provider.title)
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            StatusBannerView(
                working: store.working,
                workingMessage: store.workingMessage,
                notice: store.notice,
                onDismiss: { store.notice = nil }
            )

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

            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    store.generate()
                } label: {
                    if store.working {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label("Generate", systemImage: "square.and.pencil")
                    }
                }
                .disabled(store.working)
                .help("Generate the latest completed diary entry (⌘R)")

                Button("Open Folder", systemImage: "folder") {
                    store.openDiariesFolder()
                }
                .labelStyle(.iconOnly)
                .help("Open diary destination folder (⌘O)")
            }

            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Appearance", selection: $appearance) {
                        ForEach(AppAppearance.allCases) { mode in
                            Label(mode.title, systemImage: mode.systemImage)
                                .tag(mode)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label("Appearance", systemImage: appearance.systemImage)
                }
                .labelStyle(.iconOnly)
                .help("Appearance: \(appearance.title)")
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    openSettings()
                } label: {
                    Label(
                        "Settings",
                        systemImage: store.hasUnsavedChanges ? "gearshape.fill" : "gearshape"
                    )
                }
                .labelStyle(.iconOnly)
                .help(store.hasUnsavedChanges ? "Settings — unsaved changes (⌘,)" : "Settings (⌘,)")
            }
        }
        .frame(minWidth: 680, minHeight: 500)
        .task {
            store.refreshLastRun()
            await store.loadEntries()
            await store.refreshProviders()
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
