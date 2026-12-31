import SwiftUI

/// 新しい版が出たときだけ、フッターの上に出る 1 行
struct UpdateNotice: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        if let version = updates.available {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.circle").foregroundColor(.accentColor).accessibilityHidden(true)
                Text(String(localized: "update.available \(version)")).lineLimit(1)
                Spacer(minLength: 4)
                Link(String(localized: "update.open"), destination: UpdateChecker.releasesPage)
                    .help(String(localized: "update.how"))
                Button { updates.dismiss() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain)
                    .foregroundColor(.secondary)
                    .accessibilityLabel(String(localized: "update.dismiss"))
            }
            .font(.caption)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            Divider()
        }
    }
}
