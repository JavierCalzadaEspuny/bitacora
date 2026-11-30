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
            MainView(
                store: store,
                selectedSection: $selectedSection,
                appearance: $appearance
            )
            .preferredColorScheme(appearance.colorScheme)
        }
        .windowToolbarStyle(.unified)
        .defaultSize(width: 960, height: 680)
        .windowResizability(.contentMinSize)
        .commands {
            CommandMenu("Bitácora") {
                Button("Generate Latest Entry") {
                    store.generate()
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.working)

                Divider()

                Button("Open Diaries Folder") {
                    store.openDiariesFolder()
                }
                .keyboardShortcut("o", modifiers: .command)

                Button("Refresh Agents & Models") {
                    Task { await store.refreshProviders() }
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Divider()

                Button("Entries") { selectedSection = .entries }
                    .keyboardShortcut("1", modifiers: .command)
                Button("Explore Days") { selectedSection = .explore }
                    .keyboardShortcut("2", modifiers: .command)
            }
        }

        Settings {
            VStack(spacing: 0) {
                StatusBannerView(
                    working: false,
                    workingMessage: "",
                    notice: store.settingsNotice,
                    onDismiss: { store.settingsNotice = nil }
                )

                ConfigurationView(store: store)
            }
            .frame(minWidth: 560, idealWidth: 640, minHeight: 520, idealHeight: 680)
            .preferredColorScheme(appearance.colorScheme)
        }
        .windowResizability(.contentMinSize)
    }
}
