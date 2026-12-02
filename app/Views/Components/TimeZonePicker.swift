import SwiftUI

struct TimeZonePicker: View {
    private struct ZoneItem: Identifiable {
        let id: String
        let offsetLabel: String?
    }

    private static let allZones: [ZoneItem] = TimeZone.knownTimeZoneIdentifiers.map { id in
        ZoneItem(id: id, offsetLabel: gmtOffsetLabel(for: id))
    }

    @Binding var selection: String
    @State private var isPresented = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var matches: [ZoneItem] {
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !search.isEmpty else { return Self.allZones }
        return Self.allZones.filter { $0.id.localizedStandardContains(search) }
    }

    var body: some View {
        Button {
            query = ""
            isPresented = true
        } label: {
            HStack(spacing: 6) {
                Text(selection.isEmpty ? "Select…" : selection)
                if let offset = Self.gmtOffsetLabel(for: selection) {
                    Text(offset)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Time zone: \(selection.isEmpty ? "Not selected" : selection)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                TextField("Search time zones…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onSubmit {
                        if let first = matches.first {
                            selection = first.id
                            isPresented = false
                        }
                    }

                if matches.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollViewReader { proxy in
                        List(matches) { item in
                            Button {
                                selection = item.id
                                isPresented = false
                            } label: {
                                HStack {
                                    Text(item.id)
                                        .lineLimit(1)
                                    Spacer()
                                    if let offset = item.offsetLabel {
                                        Text(offset)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if item.id == selection {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .id(item.id)
                        }
                        .listStyle(.plain)
                        .onAppear {
                            if !selection.isEmpty {
                                proxy.scrollTo(selection, anchor: .center)
                            }
                        }
                    }
                }
            }
            .padding(12)
            .frame(minWidth: 300, idealWidth: 320, minHeight: 280, idealHeight: 300)
            .onAppear { searchFocused = true }
        }
    }

    private static func gmtOffsetLabel(for identifier: String) -> String? {
        guard let tz = TimeZone(identifier: identifier) else { return nil }
        let seconds = tz.secondsFromGMT()
        let sign = seconds >= 0 ? "+" : "-"
        let absSeconds = abs(seconds)
        let hours = absSeconds / 3600
        let minutes = (absSeconds % 3600) / 60
        return String(format: "UTC%@%02d:%02d", sign, hours, minutes)
    }
}
