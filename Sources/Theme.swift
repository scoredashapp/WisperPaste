import SwiftUI
import AppKit

struct PastePalette {
    var dark: Bool
    var background: Color { dark ? Color(red: 0.115, green: 0.119, blue: 0.128) : Color(red: 0.902, green: 0.898, blue: 0.878) }
    var text: Color { dark ? Color(red: 0.95, green: 0.95, blue: 0.94) : Color(red: 0.12, green: 0.13, blue: 0.14) }
    var secondary: Color { dark ? Color(red: 0.70, green: 0.71, blue: 0.72) : Color(red: 0.35, green: 0.36, blue: 0.36) }
    var accent: Color { dark ? Color(red: 1, green: 0.56, blue: 0.44) : Color(red: 0.71, green: 0.22, blue: 0.14) }
    var coral: Color { Color(red: 0.94, green: 0.45, blue: 0.34) }
    var highlight: Color { dark ? .white.opacity(0.055) : .white.opacity(0.85) }
    var shadow: Color { dark ? .black.opacity(0.48) : Color(red: 0.56, green: 0.55, blue: 0.52).opacity(0.34) }
    var success: Color { dark ? Color(red: 0.49, green: 0.80, blue: 0.64) : Color(red: 0.22, green: 0.43, blue: 0.31) }
}

@MainActor final class AppearanceStore: ObservableObject {
    @Published var dark = UserDefaults.standard.bool(forKey: "darkAppearance") {
        didSet { UserDefaults.standard.set(dark, forKey: "darkAppearance"); apply() }
    }
    var palette: PastePalette { PastePalette(dark: dark) }
    func apply() {
        for window in NSApp.windows where !(window is NSPanel) {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.backgroundColor = NSColor(palette.background)
        }
    }
}

struct SoftSurface: View {
    let palette: PastePalette
    var radius: CGFloat = 22
    var inset = false
    var body: some View {
        if inset {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(palette.background
                    .shadow(.inner(color: palette.shadow, radius: 6, x: 4, y: 4))
                    .shadow(.inner(color: palette.highlight, radius: 6, x: -4, y: -4)))
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(palette.background)
                .shadow(color: palette.shadow, radius: 10, x: 6, y: 6)
                .shadow(color: palette.highlight, radius: 10, x: -6, y: -6)
        }
    }
}

struct SoftButton: ButtonStyle {
    let palette: PastePalette
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(prominent ? Color(red: 0.13, green: 0.09, blue: 0.07) : palette.text)
            .padding(.horizontal, 17).padding(.vertical, 12)
            .background {
                if prominent {
                    Capsule().fill(LinearGradient(colors: [Color(red: 1, green: 0.58, blue: 0.44), palette.coral], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .overlay(Capsule().stroke(.white.opacity(0.2), lineWidth: 1))
                        .shadow(color: palette.shadow, radius: 7, x: 4, y: 4)
                        .shadow(color: palette.highlight, radius: 7, x: -4, y: -4)
                } else { SoftSurface(palette: palette, radius: 30, inset: configuration.isPressed) }
            }
            .opacity(configuration.isPressed ? 0.78 : 1)
            .contentShape(Capsule())
    }
}

struct SoftCard<Content: View>: View {
    let palette: PastePalette
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !title.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(palette.text)
                    if let subtitle { Text(subtitle).font(.system(size: 12)).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
                }
            }
            content
        }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
            .background(SoftSurface(palette: palette, radius: 26))
    }
}

struct KeyCap: View {
    let palette: PastePalette
    var body: some View {
        Text("fn").font(.system(size: 17, weight: .semibold, design: .rounded))
            .foregroundStyle(palette.text).frame(width: 51, height: 44)
            .background(SoftSurface(palette: palette, radius: 13))
            .accessibilityLabel("Fn key")
    }
}

struct ListeningBadge: View {
    let text: String
    let palette: PastePalette
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform").font(.system(size: 19, weight: .semibold)).foregroundStyle(palette.accent)
            Text(text).font(.system(size: 13, weight: .semibold, design: .rounded)).foregroundStyle(palette.text)
        }.frame(width: 280, height: 50).padding(8)
            .background(SoftSurface(palette: palette, radius: 32))
            .padding(12)
    }
}
