import SwiftUI

struct StatusBannerView: View {
    let working: Bool
    let workingMessage: String
    let notice: StatusNotice?
    let onDismiss: () -> Void

    var body: some View {
        if working {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                VStack(alignment: .leading, spacing: 2) {
                    Text(workingMessage.isEmpty ? "Working…" : workingMessage)
                        .font(.subheadline.weight(.medium))
                    Text("Reading conversations and writing your diary entry.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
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
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title)
                        .font(.subheadline.weight(.medium))
                    Text(notice.detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(4)
                }
                Spacer()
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
}
