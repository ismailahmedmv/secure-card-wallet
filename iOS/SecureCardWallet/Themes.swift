import SwiftUI
import Observation

/// Glass Light and Glass Dark, the look the app shares with NETFONE. The Kotlin side has the same colours in Themes.kt.
enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { switch self { case .system: "Automatic"; case .light: "Glass Light"; case .dark: "Glass Dark" } }
    var subtitle: String { switch self { case .system: "Follows your device's light or dark setting"; case .light: "White glass on soft colors"; case .dark: "Navy panels on a night sky" } }
    var scheme: ColorScheme? { switch self { case .system: nil; case .light: .light; case .dark: .dark } }
}

@Observable final class ThemeSettings {
    static let shared = ThemeSettings()
    var mode: ThemeMode { didSet { UserDefaults.standard.set(mode.rawValue, forKey: "theme.mode") } }

    init() {
        let args = ProcessInfo.processInfo.arguments
        let asked = args.firstIndex(of: "-themeMode").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        mode = ThemeMode(rawValue: asked ?? UserDefaults.standard.string(forKey: "theme.mode") ?? "") ?? .system
    }
}

/// The colours by what they are for. Each one follows light and dark by itself.
enum Ink {
    static let text = both(0x141821, 0xEEF2FF)
    static let secondary = both(0x565C6A, 0x93A0C4)
    static let link = both(0x3358D4, 0x8FB4FF)
    /// Behind white words, and a switch that is on.
    static let accent = both(0x3E63DD, 0x2F7CF6)
    static let danger = both(0xCE2C31, 0xFF8A8D)
    static let warning = both(0x9A5B00, 0xFFC768)
    static let good = both(0x1A7F45, 0x7EE2A8)
    static let hairline = both(0x141821, 0xA0B9FF, 0.08, 0.10)
    static let soft = both(0x3E63DD, 0xA0B9FF, 0.10, 0.16)
    static let switchOff = both(0xD3D6DE, 0x2A3557)
    static let panelTop = both(0xFFFFFF, 0x161D38, 0.78)
    static let panelBottom = both(0xFFFFFF, 0x161D38, 0.60)
    static let row = both(0xFFFFFF, 0x161D38, 0.70)
    static let panelEdge = both(0xFFFFFF, 0x2A3354)
    static let chosen = both(0xFFFFFF, 0x2F7CF6, 1, 0.38)
    /// Something that lies over other things, so nothing may shine through.
    static let popup = both(0xFFFFFF, 0x1A2246)
    static let shadow = both(0x1E285A, 0x000000, 0.12, 0)

    private static func both(_ light: UInt32, _ dark: UInt32, _ lightAlpha: Double = 1, _ darkAlpha: Double = 1) -> Color {
        let l = UIColor(Color(hex: light).opacity(lightAlpha)), d = UIColor(Color(hex: dark).opacity(darkAlpha))
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? d : l })
    }
}

extension ShapeStyle where Self == Color {
    static var dim: Color { Ink.secondary }
    static var warning: Color { Ink.warning }
    static var danger: Color { Ink.danger }
    static var good: Color { Ink.good }
}

struct AppBackground: View {
    @Environment(\.colorScheme) private var scheme
    private struct Wash { let color: UInt32, strength: Double, x: CGFloat, y: CGFloat, rx: CGFloat, ry: CGFloat }
    private static let light = [Wash(color: 0x3E63DD, strength: 0.38, x: 0, y: 0, rx: 420, ry: 340),
                                Wash(color: 0x0EA5E9, strength: 0.28, x: 1, y: 0.35, rx: 370, ry: 340),
                                Wash(color: 0x8B5CF6, strength: 0.22, x: 0, y: 1, rx: 420, ry: 390)]
    private static let dark = [Wash(color: 0x2F5BFF, strength: 0.35, x: 1, y: 0, rx: 260, ry: 260),
                               Wash(color: 0x7B3CFF, strength: 0.17, x: 0, y: 1, rx: 220, ry: 220)]

    var body: some View {
        base.overlay { GeometryReader { screen in   // an overlay, so that the washes can't make the screen in front of them wider
            let grow = max(1, screen.size.width / 390)
            let washes = scheme == .dark ? Self.dark : Self.light
            ForEach(washes.indices, id: \.self) { i in
                let w = washes[i], color = Color(hex: w.color)
                RadialGradient(colors: [color.opacity(w.strength), color.opacity(0)], center: .center, startRadius: 0, endRadius: w.rx * grow)
                    .frame(width: 2 * w.rx * grow, height: 2 * w.rx * grow)
                    .scaleEffect(y: w.ry / w.rx)
                    .position(x: screen.size.width * w.x, y: screen.size.height * w.y)
            }
        } }
        .clipped().allowsHitTesting(false).accessibilityHidden(true)
        .ignoresSafeArea()
    }
    @ViewBuilder private var base: some View {
        if scheme == .dark {
            LinearGradient(stops: [.init(color: Color(hex: 0x0B1430), location: 0), .init(color: Color(hex: 0x0A0F22), location: 0.55), .init(color: Color(hex: 0x070A17), location: 1)],
                           startPoint: UnitPoint(x: 0.4, y: 0), endPoint: UnitPoint(x: 0.6, y: 1))
        } else { Color(hex: 0xF4F6FB) }
    }
}

// MARK: - Panels, buttons and the switch

extension Shape where Self == RoundedRectangle {
    static var panel: RoundedRectangle { RoundedRectangle(cornerRadius: 18, style: .continuous) }
    static var bigButton: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }
    static var fieldBox: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }
    static var smallButton: RoundedRectangle { RoundedRectangle(cornerRadius: 10, style: .continuous) }
}

extension View {
    /// A glass panel: white in Glass Light, navy in Glass Dark.
    func appGlass<S: InsettableShape>(in shape: S) -> some View {
        background(shape.fill(LinearGradient(colors: [Ink.panelTop, Ink.panelBottom], startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(Ink.panelEdge, lineWidth: 1))
            .shadow(color: Ink.shadow, radius: 9, y: 5))
    }
    /// A button with a word on it, in the bar at the top. The bar would squeeze it until only its first letter is left.
    func inBar() -> some View { lineLimit(1).fixedSize().dynamicTypeSize(...DynamicTypeSize.xxLarge) }
    func themedRow() -> some View { listRowBackground(Ink.row).listRowSeparatorTint(Ink.hairline) }
    /// The app's background behind a form or list.
    func themedForm() -> some View { scrollContentBackground(.hidden).background(AppBackground()) }
}

struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).foregroundStyle(.white).multilineTextAlignment(.center)
            .padding(.horizontal, 20).padding(.vertical, 4).frame(minHeight: 50)
            .background(Ink.accent, in: .bigButton).contentShape(.bigButton)
            .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.4)
    }
}

/// Any other big button.
struct PanelButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.headline).multilineTextAlignment(.center)
            .foregroundStyle(configuration.role == .destructive ? Ink.danger : Ink.text)
            .padding(.horizontal, 20).padding(.vertical, 4).frame(minHeight: 50)
            .fixedSize(horizontal: false, vertical: true)   // the button grows with large text on two lines, also when the screen is full
            .appGlass(in: .bigButton).contentShape(.bigButton)
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// A small button in a bar, a card or a row: 36 high, and 44 to the touch.
struct SmallButtonStyle: ButtonStyle {
    var filled = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.subheadline.weight(.semibold)).foregroundStyle(filled ? .white : Ink.link)
            .padding(.horizontal, 12).padding(.vertical, 4).frame(minHeight: 36)
            .background(filled ? Ink.accent : Ink.soft, in: .smallButton)
            .contentShape(Rectangle().inset(by: -4))
            .opacity(enabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
    }
}

/// A button that is only a picture, in the bar at the top.
struct SquareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 17, weight: .medium)).foregroundStyle(Ink.text).labelStyle(.iconOnly)
            .frame(width: 40, height: 40).appGlass(in: .smallButton).contentShape(Rectangle().inset(by: -2))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle { static var primary: PrimaryButtonStyle { .init() } }
extension ButtonStyle where Self == PanelButtonStyle { static var panel: PanelButtonStyle { .init() } }
extension ButtonStyle where Self == SquareButtonStyle { static var square: SquareButtonStyle { .init() } }
extension ButtonStyle where Self == SmallButtonStyle {
    static var small: SmallButtonStyle { .init() }
    static var smallFilled: SmallButtonStyle { .init(filled: true) }
}

/// "Cancel" at the top of a sheet.
struct CancelItem: ToolbarContent {
    let cancel: () -> Void
    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel).buttonStyle(.small).inBar() }.sharedBackgroundVisibility(.hidden)
    }
}

/// The button that finishes a sheet.
struct DoneItem: ToolbarContent {
    let title: String
    var id = ""
    var disabled = false
    let done: () -> Void
    var body: some ToolbarContent {
        ToolbarItem(placement: .confirmationAction) { Button(title, action: done).buttonStyle(.smallFilled).inBar().disabled(disabled).accessibilityIdentifier(id) }.sharedBackgroundVisibility(.hidden)
    }
}

/// The one switch of the app: a rounded square.
struct SquareSwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 10) {
            configuration.label
            Spacer(minLength: 8)
            RoundedRectangle(cornerRadius: 9, style: .continuous).fill(configuration.isOn ? Ink.accent : Ink.switchOff).frame(width: 50, height: 30)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(.white).frame(width: 24, height: 24).shadow(color: .black.opacity(0.25), radius: 1.5, y: 1).padding(3)
                }
                .animation(.easeInOut(duration: 0.18), value: configuration.isOn)
                .opacity(enabled ? 1 : 0.4)
        }
        .contentShape(Rectangle())
        .onTapGesture { if enabled { configuration.isOn.toggle() } }
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.switch) }   // VoiceOver gets Apple's own switch
    }
}

/// Picks one of a few.
struct Segments<Value: Hashable>: View {
    let options: [(title: String, value: Value)]
    @Binding var choice: Value
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        row {
            ForEach(options, id: \.value) { o in
                let on = o.value == choice
                Button { withAnimation(.easeInOut(duration: 0.18)) { choice = o.value } } label: {
                    Text(o.title).font(.subheadline.weight(.semibold)).foregroundStyle(on ? Ink.link : Ink.text).multilineTextAlignment(.center)
                        .padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, minHeight: 36)
                        .background(on ? Ink.chosen : .clear, in: .smallButton).contentShape(Rectangle().inset(by: -4))
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4).appGlass(in: .bigButton)
    }
}

/// iOS Settings-style icon: white SF Symbol on a coloured rounded tile.
struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: .rect(cornerRadius: size * 0.27, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The app's own mark.
struct ShieldTile: View {
    var size: CGFloat = 58
    var body: some View {
        Image(systemName: "checkmark.shield").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [Color(hex: 0x2E7DF5), Color(hex: 0x0848C2)], startPoint: .top, endPoint: .bottom), in: .rect(cornerRadius: size * 0.25, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// Label with a coloured icon tile (colour chosen from the symbol so call sites stay simple).
struct TileLabel: View {
    @Environment(\.isEnabled) private var enabled
    let title: String
    let symbol: String
    let detail: String?
    let destructive: Bool
    init(_ title: String, systemImage: String, detail: String? = nil, destructive: Bool = false) { self.title = title; symbol = systemImage; self.detail = detail; self.destructive = destructive }
    var body: some View {
        Label {
            VStack(alignment: .leading) {
                Text(title).foregroundStyle(destructive ? Ink.danger : Ink.text)
                if let detail { Text(detail).font(.caption).foregroundStyle(.dim) }
            }
        } icon: { IconTile(symbol: symbol, color: Self.color(for: symbol)) }
        .opacity(enabled ? 1 : 0.4)
    }
    static func color(for s: String) -> Color {
        let map: [(String, UInt32)] = [
            ("faceid", 0x34C759), ("touchid", 0xFF375F), ("opticid", 0x34C759), ("eye", 0x5856D6), ("circle.grid", 0x8E8E93), ("lock", 0x0A84FF), ("app.badge", 0xFF3B30),
            ("paintbrush", 0xAF52DE), ("icloud", 0x0A84FF), ("externaldrive", 0x34C759), ("arrow.up", 0x00B8B0), ("arrow.down", 0x32ADE6),
            ("key", 0xFF9500), ("person.crop.circle.badge.xmark", 0xFF3B30), ("person", 0x636366), ("rectangle.portrait", 0x8E8E93), ("trash", 0xFF3B30), ("arrow.triangle", 0x32ADE6),
            ("arrow.clockwise", 0x0A84FF), ("apple", 0x000000), ("g.circle", 0xEA4335), ("envelope", 0x0A84FF), ("creditcard", 0x0A84FF),
            ("tag", 0xFF9500), ("note", 0xE5A800), ("calendar", 0xFF3B30), ("bell", 0xFF9500), ("tray", 0x0A84FF), ("paperplane", 0x32ADE6), ("ladybug", 0x8E8E93),
            ("exclamationmark", 0xFF9500), ("shield", 0x30D158), ("hand.raised", 0x5E5CE6)]
        return Color(hex: map.first { s.hasPrefix($0.0) }?.1 ?? 0x8E8E93)
    }
}

// MARK: - Picker

struct ThemePicker: View {
    var body: some View {
        let t = ThemeSettings.shared
        Form {
            Section {
                ForEach(ThemeMode.allCases) { m in
                    Button { withAnimation { t.mode = m } } label: {
                        HStack(spacing: 14) {
                            ThemePreview(mode: m).frame(width: 64, height: 110)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(m.title).font(.headline).foregroundStyle(Ink.text)
                                Text(m.subtitle).font(.subheadline).foregroundStyle(.dim)
                            }
                            Spacer()
                            Image(systemName: "checkmark").font(.headline).foregroundStyle(Ink.link).opacity(t.mode == m ? 1 : 0).accessibilityHidden(true)
                        }.padding(.vertical, 4)
                    }
                    .accessibilityIdentifier("theme.\(m.rawValue)").accessibilityAddTraits(t.mode == m ? .isSelected : [])
                }
            }.themedRow()
        }
        .themedForm()
        .navigationTitle("Theme")
    }
}

/// Tiny phone-shaped preview of a theme. Automatic shows half of each.
struct ThemePreview: View {
    let mode: ThemeMode
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            if mode != .dark { screen.environment(\.colorScheme, .light) }
            if mode != .light {
                screen.environment(\.colorScheme, .dark)
                    .mask(alignment: .trailing) { GeometryReader { g in Rectangle().frame(width: mode == .system ? g.size.width / 2 : g.size.width).frame(maxWidth: .infinity, alignment: .trailing) } }
            }
        }
        .clipShape(shape).overlay(shape.strokeBorder(Ink.text.opacity(0.15), lineWidth: 1)).accessibilityHidden(true)
    }
    private var screen: some View { ThemePreviewScreen() }
}

private struct ThemePreviewScreen: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark, row = dark ? Color(hex: 0x161D38) : .white.opacity(0.85)
        ZStack {
            LinearGradient(colors: dark ? [Color(hex: 0x1A2E78), Color(hex: 0x0A0F22), Color(hex: 0x070A17)] : [Color(hex: 0xB3C0F1), Color(hex: 0xDDF0FA), Color(hex: 0xDCD0FB)],
                           startPoint: dark ? .topTrailing : .topLeading, endPoint: .bottomLeading)
            VStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 5).fill(Theme.gradient(0)).frame(height: 30)
                RoundedRectangle(cornerRadius: 5).fill(Theme.gradient(2)).frame(height: 18)
                ForEach(0..<2, id: \.self) { _ in RoundedRectangle(cornerRadius: 4).fill(row).frame(height: 11) }
                Spacer()
                Capsule().fill(row).frame(height: 12)
            }.padding(7)
        }
    }
}
