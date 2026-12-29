import SwiftUI
import Observation
import CoreImage.CIFilterBuiltins

extension Color {
    init(hex: UInt32) { self.init(red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255) }
}

enum Theme {
    static let gradients: [[Color]] = [
        [Color(hex: 0x2B5CFF), Color(hex: 0x0B1A5E)], [Color(hex: 0x0F2027), Color(hex: 0x2C5364)],
        [Color(hex: 0x8E2DE2), Color(hex: 0x4A00E0)], [Color(hex: 0xF7971E), Color(hex: 0xD9475B)],
        [Color(hex: 0x11998E), Color(hex: 0x1F7A4D)], [Color(hex: 0x3A3D44), Color(hex: 0x15161A)],
        [Color(hex: 0xDA4453), Color(hex: 0x89216B)], [Color(hex: 0x00B4DB), Color(hex: 0x005C97)]
    ]
    /// What VoiceOver calls each gradient.
    static let colorNames = ["Blue", "Dark teal", "Purple", "Orange", "Green", "Graphite", "Red", "Light blue"]
    static func gradient(_ i: Int) -> LinearGradient {
        let n = gradients.count
        return LinearGradient(colors: gradients[((i % n) + n) % n], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// The card list shows whole card numbers. Set this to false to show only the last four digits there.
let listsShowFullNumbers = true

/// Turns around like a real card: the side facing away is never visible, also halfway through.
private struct TwoSides<Front: View, Back: View>: View, Animatable {
    var degrees: Double
    let front: Front
    let back: Back
    var animatableData: Double { get { degrees } set { degrees = newValue } }

    var body: some View {
        let away = CardTurn.showsBack(degrees)
        ZStack {
            // Only the side that shows exists: a hidden one was still found by name, and every card in the list drew both.
            if away { back.rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0)).transition(.identity) } else { front.transition(.identity) }
        }
        .rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
    }
}

extension Animation {
    /// Turning a card over. With "Reduce Motion" on, the other side simply appears.
    @MainActor static var cardFlip: Animation? { UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.45) }
}

/// How far a card is turned, in degrees. It can go round and round: every half turn shows the other side.
@MainActor @Observable final class CardTurn {
    private(set) var degrees = 0.0
    private var rest = 0.0
    /// The side it is on, or on its way to.
    var turned: Bool { Int((rest / 180).rounded()) % 2 != 0 }
    nonisolated static func showsBack(_ degrees: Double) -> Bool { cos(degrees * .pi / 180) < 0 }

    /// Follows the finger, which has moved this many degrees since it came down.
    func drag(_ by: Double) { degrees = rest + min(max(by, -180), 180) }
    /// Turns over after a good part of the way or a quick flick (in degrees a second), and otherwise falls back.
    func release(_ by: Double, speed: Double) {
        if abs(by) > 35 || abs(speed) > 250 && speed * by > 0 { flip(by > 0 ? 1 : -1) } else { settle() }
    }
    func flip(_ direction: Double = 1) { rest += 180 * direction; settle() }
    func settle() { withAnimation(Animation.cardFlip) { degrees = rest } }
}

/// A bank card that turns over when it is swiped left or right, or tapped.
struct TurningCard: View {
    let item: VaultItem
    let turn: CardTurn
    var showCode = false
    @State private var width: CGFloat = 1

    var body: some View {
        CardFace(item: item, degrees: turn.degrees, showCode: showCode)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = max($0, 1) }
            .onTapGesture { turn.flip() }
            .gesture(SidewaysSwipe { state, moved, speed in
                let perPoint = 180 / width
                switch state {
                case .began, .changed: if !UIAccessibility.isReduceMotionEnabled { turn.drag(moved * perPoint) }
                case .ended: turn.release(moved * perPoint, speed: speed * perPoint)
                default: turn.settle()
                }
            })
            .accessibilityIdentifier("turningCard")
    }
}

/// A drag to the left or right. Up and down still scrolls, and a swipe that starts at the edge of the screen still goes back.
private struct SidewaysSwipe: UIGestureRecognizerRepresentable {
    let moved: (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            // How far the finger went decides. Its speed can already be 0 when the phone is busy, and then the swipe was lost.
            let way = pan.translation(in: pan.view), speed = pan.velocity(in: pan.view)
            return way == .zero ? abs(speed.x) > abs(speed.y) : abs(way.x) > abs(way.y)
        }
        /// Scrolling, and going back with a swipe that starts on the card, wait until it is clear that this isn't a turn.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }
    }
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1; pan.delegate = context.coordinator
        return pan
    }
    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        moved(pan.state, pan.translation(in: pan.view).x, pan.velocity(in: pan.view).x)
    }
}

/// The picture of a card. In a list its name is on it; elsewhere the name stands above it. `preview` shows what is still missing.
struct CardFace: View {
    let item: VaultItem
    var degrees = 0.0
    var showCode = false
    var inList = false
    var preview = false
    private let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

    var body: some View {
        TwoSides(degrees: degrees, front: front, back: back)
        .aspectRatio(1.586, contentMode: .fit)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)   // a card keeps its shape, so its text can't keep growing. The same details are below it at full size.
        .accessibilityElement(children: .combine)
        .contentShape([.interaction, .accessibility], shape)   // without it, the circle that is cut off below still takes taps meant for what is above the card
    }

    private var base: some View {
        shape.fill(Theme.gradient(item.colorIndex))
            .overlay { GeometryReader { g in
                Circle().fill(.white.opacity(0.09)).frame(width: g.size.width * 0.84).position(x: g.size.width * 0.94, y: g.size.height * 0.12)
            }.allowsHitTesting(false).accessibilityHidden(true) }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 1))
            .shadow(color: .black.opacity(0.28), radius: 10, y: 7)
    }

    private var isBank: Bool { item.kind == .bankCard }

    @ViewBuilder private var front: some View {
        base.overlay { Group { if isBank { bankFront } else { memberFront } }.foregroundStyle(.white) }
    }

    private var bankFront: some View {
        VStack(alignment: .leading, spacing: 0) {
            if inList {
                HStack {
                    Text(item.title).font(.headline).lineLimit(1)
                    Spacer()
                    let status = CardLogic.expiryStatus(item.expiry)
                    if status == .soon || status == .expired {
                        Text(status == .expired ? "EXPIRED" : "EXPIRES SOON").font(.system(size: 10, weight: .bold)).foregroundStyle(Color(hex: 0x2B1D00)).fixedSize()
                            .padding(.horizontal, 8).padding(.vertical, 3).background(Color(hex: 0xFFC768), in: .rect(cornerRadius: 6))
                    }
                }
                Spacer(minLength: 0)
            }
            Chip()
            Spacer(minLength: 0)
            number(inList && !listsShowFullNumbers ? CardLogic.masked(item.number) : CardLogic.formatted(item.number), missing: "•••• •••• •••• ••••", size: 21)
                .shadow(color: .black.opacity(0.45), radius: 1, y: 1.5)   // raised, like on a real card
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 3) {
                    if !item.expiry.isEmpty || preview {
                        HStack(spacing: 8) {
                            Text("VALID THRU").font(.system(size: 9)).opacity(0.85)
                            Text(item.expiry.isEmpty ? "MM/YY" : item.expiry).font(.system(size: 14, weight: .semibold))
                        }.padding(.bottom, 3)
                    }
                    if !item.holder.isEmpty || preview { Text((item.holder.isEmpty ? "Cardholder" : item.holder).uppercased()).font(.system(size: 13, weight: .semibold)).lineLimit(1) }
                    if !inList, !item.account.isEmpty || preview {
                        Text(item.account.isEmpty ? "Account number" : item.account).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
                Spacer(minLength: 8)
                brand
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 16)
    }

    private var memberFront: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.title.isEmpty ? "New card" : item.title).font(.headline).lineLimit(1)
                Spacer()
                Text("MEMBER").font(.system(size: 17, weight: .heavy)).italic().fixedSize()
            }
            Spacer(minLength: 0)
            Image(systemName: "barcode").font(.system(size: 34)).accessibilityHidden(true)
            Spacer(minLength: 0)
            number(item.number, missing: "", size: 19)
            if !item.holder.isEmpty { Text(item.holder.uppercased()).font(.system(size: 13, weight: .semibold)).lineLimit(1).padding(.top, 10) }
        }
        .padding(20)
    }

    @ViewBuilder private func number(_ text: String, missing: String, size: CGFloat) -> some View {
        let shown = text.isEmpty && preview ? missing : text
        if !shown.isEmpty { Text(shown).font(.system(size: size, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.4) }
    }

    private var brand: some View { Text(CardLogic.brand(for: item.number).rawValue).font(.system(size: 20, weight: .heavy)).italic().fixedSize() }

    @ViewBuilder private var back: some View {
        if isBank {
            base.overlay {
                VStack(alignment: .leading, spacing: 0) {
                    Rectangle().fill(Color(hex: 0x0B0C0F)).frame(height: 42)
                    Spacer(minLength: 0)
                    HStack(spacing: 8) {
                        field("SIGNATURE") {
                            Text(item.holder).font(.system(size: 16, design: .serif)).italic().foregroundStyle(Color(hex: 0x20283C)).lineLimit(1)
                                .padding(.horizontal, 10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).background(Stripes().fill(Color(hex: 0xE3E8F4)))
                        }
                        field("SECURITY CODE") {
                            Text(item.cvv.isEmpty ? "—" : showCode ? item.cvv : dots(item.cvv)).font(.system(size: 16, weight: .bold, design: .monospaced)).foregroundStyle(Color(hex: 0x141821))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }.frame(width: 88)
                    }.padding(.horizontal, 20)
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom) { Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1); Spacer(minLength: 8); brand }.padding(.horizontal, 20)
                }
                .padding(.vertical, 20).foregroundStyle(.white)
            }
        }
    }
    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 9)).opacity(0.85).fixedSize()
            content().frame(height: 36).background(.white).clipShape(.rect(cornerRadius: 6))
        }
    }
}

/// As many dots as there are letters, but not so many that it tells how long a password is.
func dots(_ s: String) -> String { String(repeating: "•", count: min(max(s.count, 3), 16)) }

private struct Chip: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Color(hex: 0xF1CF73), Color(hex: 0xC99A35)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Contacts().stroke(Color(hex: 0x553A00).opacity(0.45), lineWidth: 1)).frame(width: 42, height: 31).accessibilityHidden(true)
    }
    private struct Contacts: Shape {
        func path(in r: CGRect) -> Path {
            Path { p in
                for x in [0.35, 0.65] { p.move(to: CGPoint(x: r.width * x, y: 0)); p.addLine(to: CGPoint(x: r.width * x, y: r.height)) }
                for y in [0.33, 0.67] {
                    p.move(to: CGPoint(x: 0, y: r.height * y)); p.addLine(to: CGPoint(x: r.width * 0.35, y: r.height * y))
                    p.move(to: CGPoint(x: r.width * 0.65, y: r.height * y)); p.addLine(to: CGPoint(x: r.width, y: r.height * y))
                }
            }
        }
    }
}

/// The pattern of the signature strip.
private struct Stripes: Shape {
    func path(in r: CGRect) -> Path {
        Path { p in
            for x in stride(from: -r.height, to: r.width, by: 10) {
                p.move(to: CGPoint(x: x, y: r.height)); p.addLine(to: CGPoint(x: x + 4, y: r.height))
                p.addLine(to: CGPoint(x: x + 4 + r.height * 0.6, y: 0)); p.addLine(to: CGPoint(x: x + r.height * 0.6, y: 0)); p.closeSubpath()
            }
        }
    }
}

struct BarcodeView: View {
    let text: String
    var body: some View {
        if let img = Self.make(text) { Image(uiImage: img).interpolation(.none).resizable().accessibilityLabel("Barcode") } else { Text(text) }
    }
    /// Card numbers are often typed in groups, but the barcode on the card has no spaces.
    static func clean(_ s: String) -> String {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.allSatisfy { $0.isASCII && $0.isNumber || $0 == " " } ? t.replacingOccurrences(of: " ", with: "") : t
    }
    static func make(_ s: String) -> UIImage? {
        let f = CIFilter.code128BarcodeGenerator()
        f.message = Data(clean(s).utf8); f.quietSpace = 4
        guard let out = f.outputImage, let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

struct StrengthBar: View {
    let password: String
    var body: some View {
        let s = PasswordGenerator.strength(password)
        let color: Color = [Ink.danger, Ink.danger, Ink.warning, Ink.good, Ink.good][s]
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { i in Capsule().fill(i < s ? color : Color.primary.opacity(0.15)).frame(height: 6) }
            Text(["Very weak", "Weak", "Fair", "Strong", "Very strong"][s]).font(.caption).foregroundStyle(.dim).frame(minWidth: 80, alignment: .trailing).fixedSize()
        }
    }
}
