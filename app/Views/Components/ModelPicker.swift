import SwiftUI

struct ModelPicker: View {
    @Binding var selection: String
    let models: [OpenRouterModel]
    @State private var isPresented = false
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    private var selectedDisplayName: String {
        if selection.isEmpty { return "Select…" }
        return models.first(where: { $0.id == selection })?.displayName ?? selection
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var matches: [OpenRouterModel] {
        guard !trimmedQuery.isEmpty else { return models }
        return models.filter {
            $0.id.localizedStandardContains(trimmedQuery) || ($0.name ?? "").localizedStandardContains(trimmedQuery)
        }
    }

    var body: some View {
        Button {
            query = ""
            isPresented = true
        } label: {
            HStack(spacing: 6) {
                Text(selectedDisplayName)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Model: \(selection.isEmpty ? "Not selected" : selectedDisplayName)")
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 8) {
                TextField("Search models…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onSubmit {
                        if let exact = matches.first(where: { $0.id == trimmedQuery }) {
                            selection = exact.id
                            isPresented = false
                        } else if let first = matches.first {
                            selection = first.id
                            isPresented = false
                        } else if !trimmedQuery.isEmpty {
                            selection = trimmedQuery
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
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.displayName)
                                            .lineLimit(1)
                                        if item.displayName != item.id {
                                            Text(item.id)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if let context = item.resolvedContextLength {
                                        Text(Self.formatContext(context))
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

                if !trimmedQuery.isEmpty && !models.contains(where: { $0.id == trimmedQuery }) {
                    Divider()
                    Button {
                        selection = trimmedQuery
                        isPresented = false
                    } label: {
                        HStack {
                            Image(systemName: "plus.circle")
                            Text("Use \"\(trimmedQuery)\"")
                                .lineLimit(1)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 2)
                }
            }
            .padding(12)
            .frame(minWidth: 360, idealWidth: 400, minHeight: 300, idealHeight: 340)
            .onAppear { searchFocused = true }
        }
    }

    private static func formatContext(_ tokens: Int) -> String {
        if tokens >= 1_000_000 {
            let value = Double(tokens) / 1_000_000.0
            return String(format: "%.1fM", value).replacingOccurrences(of: ".0M", with: "M")
        }
        if tokens >= 1_000 {
            return "\(tokens / 1_000)K"
        }
        return "\(tokens)"
    }
}
