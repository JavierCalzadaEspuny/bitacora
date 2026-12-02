import Darwin
import SwiftUI

@main
struct DiaryApp: App {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--run-scheduled" {
            exit(DiaryEnvironment.runScheduled())
        }
        launchUI(Self.self)
    }

    private static func launchUI<A: App>(_ app: A.Type) {
        A.main()
    }

    @State private var store = DiaryStore()
    @State private var selectedSection: AppSection = .entries
    @AppStorage("appearance") private var appearance = AppAppearance.system

    var body: some Scene {
        WindowGroup("Bitácora") {
            MainView(store: store, selectedSection: $selectedSection)
                .environment(\.locale, Locale(identifier: "en_US"))
                .preferredColorScheme(appearance.colorScheme)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 960, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Bitácora") {
                Button("Generate Latest Entry") { store.generate() }
                    .keyboardShortcut("r", modifiers: .command)
                    .disabled(store.working || store.settingsSaving)

                Divider()

                Button("Open Diaries Folder") { store.openDiariesFolder() }
                    .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("Entries") { selectedSection = .entries }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Days") { selectedSection = .explore }
                    .keyboardShortcut("2", modifiers: .command)
            }
        }

        Settings {
            SettingsView(store: store, appearance: $appearance)
                .environment(\.locale, Locale(identifier: "en_US"))
                .frame(minWidth: 560, idealWidth: 640, minHeight: 520, idealHeight: 680)
                .preferredColorScheme(appearance.colorScheme)
        }
        .windowResizability(.contentMinSize)
    }
}

/// Settings edit a draft copy so changes apply only on Save.
private struct SettingsView: View {
    let store: DiaryStore
    @Binding var appearance: AppAppearance
    @State private var draft = DiaryStore(loadSaved: false)
    @State private var draftAppearance = AppAppearance.system

    var body: some View {
        VStack(spacing: 0) {
            StatusBannerView(
                working: false,
                workingMessage: "",
                notice: draft.settingsNotice,
                onDismiss: { draft.settingsNotice = nil }
            )
            ConfigurationView(
                store: draft,
                appearance: $draftAppearance,
                savedAppearance: appearance,
                lastRun: store.lastRun,
                isBusy: store.working || store.saving,
                onRefreshLastRun: { store.refreshLastRun() },
                onSaved: { snapshot in
                    store.applySaved(snapshot)
                    store.refreshEntries()
                    appearance = draftAppearance
                },
                onSaving: { store.settingsSaving = $0 }
            )
        }
        .onAppear {
            draft.applySaved(store.currentSnapshot, models: draft.availableModels)
            draft.apiKeyInput = ""
            draft.settingsNotice = nil
            draftAppearance = appearance
        }
        .onDisappear {
            store.refreshKeychainStatus()
        }
    }
}
