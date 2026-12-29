import SwiftUI
import Observation

enum ThemeStyle: String, CaseIterable, Identifiable {
    case refined27, glass26
    var id: String { rawValue }
    var title: String { self == .refined27 ? "Refined Glass" : "Clear Glass" }
    var subtitle: String { self == .refined27 ? "Frosted, high contrast, calm" : "Clear, colourful, playful" }
}

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: "Automatic"; case .light: "Light"; case .dark: "Dark" } }
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

@Observable final class ThemeSettings {
    static let shared = ThemeSettings()
    var style: ThemeStyle { didSet { UserDefaults.standard.set(style.rawValue, forKey: "theme.style") } }
    var mode: ThemeMode { didSet { UserDefaults.standard.set(mode.rawValue, forKey: "theme.mode") } }

    init() {
        let args = ProcessInfo.processInfo.arguments
        func arg(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        style = ThemeStyle(rawValue: arg("-themeStyle") ?? UserDefaults.standard.string(forKey: "theme.style") ?? "") ?? .refined27
        mode = ThemeMode(rawValue: arg("-themeMode") ?? UserDefaults.standard.string(forKey: "theme.mode") ?? "") ?? .system
    }

    func accent(_ s: ColorScheme) -> Color {
        switch (style, s) {
        case (.refined27, .dark): Color(hex: 0x5B9CFF)
        case (.refined27, _): Color(hex: 0x0A64FF)
        case (.glass26, .dark): Color(hex: 0xA78BFF)
        case (.glass26, _): Color(hex: 0x6D4DFF)
        }
    }
    /// Background for list rows that sit directly on the themed background.
    func rowFill(_ s: ColorScheme) -> Color {
        switch (style, s) {
        case (.refined27, .dark): Color(hex: 0x2C2E36).opacity(0.72)
        case (.refined27, _): Color.white.opacity(0.8)
        case (.glass26, .dark): Color.white.opacity(0.08)
        case (.glass26, _): Color.white.opacity(0.45)
        }
    }
    func glass(_ s: ColorScheme) -> Glass {
        switch (style, s) {
        case (.refined27, .dark): .regular.tint(Color(hex: 0x2C2E36).opacity(0.6))
        case (.refined27, _): .regular.tint(Color.white.opacity(0.65))
        case (.glass26, _): .regular
        }
    }
}

struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = ThemeSettings.shared
        ZStack {   // the blobs are wider than an iPhone. As overlays they can't make the screen in front of them wider too.
            switch (t.style, scheme) {
            case (.refined27, .dark):
                LinearGradient(colors: [Color(hex: 0x0D0F14), Color(hex: 0x05060A)], startPoint: .top, endPoint: .bottom)
            case (.refined27, _):
                LinearGradient(colors: [Color(hex: 0xF4F6FB), Color(hex: 0xE8ECF5)], startPoint: .top, endPoint: .bottom)
            case (.glass26, .dark):
                Color(hex: 0x100E24).overlay { blob(0x5E1F80, x: -150, y: -330, size: 460); blob(0x1B3F86, x: 190, y: -60, size: 480); blob(0x0C5A4D, x: -90, y: 380, size: 480) }
            case (.glass26, _):
                Color(hex: 0xD9D0FF).overlay { blob(0xFFC2EE, x: -150, y: -330, size: 460); blob(0xB3D4FF, x: 190, y: -60, size: 500); blob(0xB4F5E2, x: -90, y: 380, size: 500) }
            }
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.3), value: t.style)
    }
    private func blob(_ hex: UInt32, x: CGFloat, y: CGFloat, size: CGFloat) -> some View {
        Circle().fill(Color(hex: hex)).frame(width: size, height: size).blur(radius: 110).offset(x: x, y: y)
    }
}

private struct AppGlass<S: Shape>: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let shape: S; let interactive: Bool; let tint: Color?
    func body(content: Content) -> some View {
        var g = ThemeSettings.shared.glass(scheme)
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return content.glassEffect(g, in: shape)
    }
}

extension View {
    /// Liquid Glass that follows the selected theme (clear for iOS 26, frosted/tinted for iOS 27).
    func appGlass<S: Shape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        modifier(AppGlass(shape: shape, interactive: interactive, tint: tint))
    }
    func themedRow() -> some View { modifier(ThemedRow()) }
}

private struct ThemedRow: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View { content.listRowBackground(ThemeSettings.shared.rowFill(scheme)) }
}

/// iOS Settings-style icon: white SF Symbol on a coloured rounded tile.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 29
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color.gradient, in: .rect(cornerRadius: size * 0.24, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: size * 0.24, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .accessibilityHidden(true)
    }
}

/// Label with a coloured icon tile (colour chosen from the symbol so call sites stay simple).
struct TileLabel: View {
    let title: String
    let symbol: String
    let detail: String?
    init(_ title: String, systemImage: String, detail: String? = nil) { self.title = title; symbol = systemImage; self.detail = detail }
    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
        } icon: { IconTile(symbol: symbol, color: Self.color(for: symbol)) }
    }
    static func color(for s: String) -> Color {
        let map: [(String, UInt32)] = [
            ("faceid", 0x34C759), ("touchid", 0xFF375F), ("opticid", 0x34C759), ("eye", 0x5856D6), ("circle.grid", 0x8E8E93), ("lock", 0x0A84FF), ("app.badge", 0xFF2D55),
            ("paintbrush", 0xAF52DE), ("icloud", 0x0A84FF), ("externaldrive", 0x34A853), ("arrow.up", 0x30B0C7), ("arrow.down", 0x5AC8FA),
            ("key", 0xFF9F0A), ("person.crop.circle.badge.xmark", 0xFF3B30), ("person", 0x636366), ("rectangle.portrait", 0x8E8E93), ("trash", 0xFF3B30), ("arrow.triangle", 0x32ADE6),
            ("arrow.clockwise", 0x0A84FF), ("apple", 0x000000), ("g.circle", 0xEA4335), ("envelope", 0x0A84FF), ("creditcard", 0x0A64FF),
            ("tag", 0xFF9500), ("note", 0xFFCC00), ("exclamationmark", 0xFF9500), ("shield", 0x30D158), ("hand.raised", 0x5E5CE6)]
        return Color(hex: map.first { s.hasPrefix($0.0) }?.1 ?? 0x8E8E93)
    }
}

// MARK: - Picker

struct ThemePicker: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        @Bindable var t = ThemeSettings.shared
        Form {
            Section {
                ForEach(ThemeStyle.allCases) { s in
                    Button { withAnimation { t.style = s } } label: {
                        HStack(spacing: 14) {
                            ThemePreview(style: s, dark: scheme == .dark).frame(width: 64, height: 110)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(s.title).font(.headline).foregroundStyle(.primary)
                                Text(s.subtitle).font(.subheadline).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: t.style == s ? "checkmark.circle.fill" : "circle")
                                .font(.title2).foregroundStyle(t.style == s ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        }.padding(.vertical, 4)
                    }
                    .accessibilityIdentifier("theme.\(s.rawValue)")
                    .themedRow()
                }
            } header: { Text("Style") }
            Section {
                Picker("Appearance", selection: $t.mode) { ForEach(ThemeMode.allCases) { Text($0.title).tag($0) } }
                    .pickerStyle(.segmented).accessibilityIdentifier("theme.mode")
            } header: { Text("Light or dark") } footer: { Text("Automatic follows your device's Light/Dark setting.") }
            .themedRow()
        }
        .scrollContentBackground(.hidden).background(AppBackground())
        .navigationTitle("Theme")
    }
}

/// Tiny phone-shaped preview of a theme.
struct ThemePreview: View {
    let style: ThemeStyle
    let dark: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            switch (style, dark) {
            case (.refined27, true): Color(hex: 0x0B0D12)
            case (.refined27, false): Color(hex: 0xEFF2F8)
            case (.glass26, true): LinearGradient(colors: [Color(hex: 0x5E1F80), Color(hex: 0x1B3F86), Color(hex: 0x0C5A4D)], startPoint: .topLeading, endPoint: .bottomTrailing)
            case (.glass26, false): LinearGradient(colors: [Color(hex: 0xFFC2EE), Color(hex: 0xB3D4FF), Color(hex: 0xB4F5E2)], startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 5).fill(LinearGradient(colors: [Color(hex: 0x1E3A8A), Color(hex: 0x60A5FA)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(height: 30)
                RoundedRectangle(cornerRadius: 5).fill(LinearGradient(colors: [Color(hex: 0x7C2D12), Color(hex: 0xFB923C)], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(height: 18)
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 4).fill(rowColor).frame(height: 11)
                }
                Spacer()
                Capsule().fill(rowColor).frame(height: 12)
            }.padding(7)
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.15), lineWidth: 1))
    }
    private var rowColor: Color {
        switch (style, dark) {
        case (.refined27, true): Color(hex: 0x2C2E36)
        case (.refined27, false): .white
        case (_, true): .white.opacity(0.25)
        case (_, false): .white.opacity(0.6)
        }
    }
}
