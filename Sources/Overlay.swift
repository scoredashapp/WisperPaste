import AppKit
import SwiftUI

final class PreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor final class LiveOverlayState: ObservableObject {
    @Published var phase = "Listening"
    @Published var source = ""
    @Published var output = ""
    @Published var language = ""
    @Published var target = ""
    @Published var notice = ""
    @Published var converting = false
}

struct LiveOverlay: View {
    @ObservedObject var state: LiveOverlayState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(Color(red: 0.96, green: 0.46, blue: 0.34)).frame(width: 6, height: 6)
                Text(state.phase).font(.system(size: 11, weight: .semibold))
                Spacer()
                Text(state.language).font(.system(size: 10)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Text(state.output.isEmpty ? (state.source.isEmpty ? "Speak while holding Fn…" : state.source) : state.output)
                .font(.system(size: 15, weight: .medium)).lineLimit(2).truncationMode(.head)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .topLeading)
                .accessibilityLabel("Live dictation preview")
            if state.converting && !state.source.isEmpty && state.output != state.source {
                Text("Heard: " + state.source).font(.system(size: 10)).foregroundStyle(.white.opacity(0.7)).lineLimit(1).truncationMode(.head)
            }
            Text(state.notice.isEmpty ? "Typing in " + state.target : state.notice)
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
        }.padding(16).frame(width: 500, height: 132, alignment: .topLeading)
            .foregroundStyle(.white).background(Color(red: 0.11, green: 0.12, blue: 0.14))
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.14), lineWidth: 1))
            .padding(10).allowsHitTesting(false).preferredColorScheme(.dark)
    }
}
