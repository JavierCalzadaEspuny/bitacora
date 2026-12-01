import SwiftUI

struct StatusBannerView: View {
    let working: Bool
    let workingMessage: String
    let notice: StatusNotice?
    let onDismiss: () -> Void
    @State private var showingDetails = false

    var body: some View {
        if working {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text(workingMessage.isEmpty ? "Working…" : workingMessage)
                    .font(.subheadline.weight(.medium))
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
            .overlay(alignment: .bottom) { Divider() }
        } else if let notice {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: notice.systemImage)
                    .foregroundStyle(notice.tint)
                    .padding(.top, 2)
                Text(isShort(notice.detail) ? notice.detail : notice.title)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if !isShort(notice.detail) {
                    Button("Details") { showingDetails = true }
                        .popover(isPresented: $showingDetails) {
                            ViewThatFits(in: .vertical) {
                                Text(notice.detail)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)
                                ScrollView {
                                    Text(notice.detail)
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .frame(width: 328, alignment: .leading)
                            .frame(maxHeight: 148, alignment: .topLeading)
                            .padding(16)
                        }
                }
                Button("Dismiss", systemImage: "xmark", action: onDismiss)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private func isShort(_ detail: String) -> Bool {
        detail.count <= 100 && !detail.contains("\n")
    }
}
