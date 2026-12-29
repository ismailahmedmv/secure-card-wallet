import SwiftUI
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

/// Turns around like a real card: the side facing away is never visible, also halfway through.
private struct TwoSides<Front: View, Back: View>: View, Animatable {
    var degrees: Double
    let front: Front
    let back: Back
    var animatableData: Double { get { degrees } set { degrees = newValue } }

    var body: some View {
        ZStack {
            front.opacity(degrees > 90 ? 0 : 1)
            back.opacity(degrees > 90 ? 1 : 0).rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
        }
        .rotation3DEffect(.degrees(degrees), axis: (x: 0, y: 1, z: 0))
    }
}

extension Animation {
    /// Turning a card over. With "Reduce Motion" on, the other side simply appears.
    @MainActor static var cardFlip: Animation? { UIAccessibility.isReduceMotionEnabled ? nil : .spring(duration: 0.6) }
}

struct CardFace: View {
    let item: VaultItem
    var flipped = false
    var reveal = false
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        TwoSides(degrees: flipped ? 180 : 0, front: front, back: back)
        .aspectRatio(1.586, contentMode: .fit)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)   // a card keeps its shape, so its text can't keep growing. The same details are below it at full size.
        .accessibilityElement(children: .combine)
        .contentShape([.interaction, .accessibility], shape)   // without it, the circle that is cut off below still takes taps meant for what is above the card
    }

    private var base: some View {
        shape.fill(Theme.gradient(item.colorIndex))
            .overlay(shape.fill(LinearGradient(colors: [.white.opacity(0.30), .clear, .white.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing)))
            .overlay(Circle().fill(.white.opacity(0.10)).frame(width: 280).offset(x: 150, y: -100).allowsHitTesting(false).accessibilityHidden(true))
            .clipShape(shape)
            .overlay(shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.75), .white.opacity(0.05), .white.opacity(0.35)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 16, y: 10)
    }

    private var isBank: Bool { item.kind == .bankCard }
    private var status: ExpiryStatus { isBank ? CardLogic.expiryStatus(item.expiry) : .unknown }

    private var front: some View {
        base.overlay {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title.isEmpty ? "New card" : item.title).font(.headline).lineLimit(1)
                    Spacer()
                    Text(isBank ? CardLogic.brand(for: item.number).rawValue : "MEMBER")
                        .font(.system(.headline, design: .rounded).weight(.heavy)).italic()
                }
                Spacer()
                if isBank {
                    HStack {
                        RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [Color(hex: 0xF5D37A), Color(hex: 0xBF9532)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 44, height: 32)
                        Spacer()
                        if status == .soon || status == .expired {   // not beside the name, which needs the room
                            Text(status == .expired ? "EXPIRED" : "EXPIRES SOON").font(.caption2.bold()).lineLimit(1)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(.orange.opacity(0.9), in: .capsule)
                        }
                    }
                } else {
                    Image(systemName: "barcode").font(.system(size: 34))
                }
                Spacer()
                Text(isBank && !reveal ? CardLogic.masked(item.number) : (isBank ? CardLogic.formatted(item.number) : item.number))
                    .font(.system(size: 20, weight: .semibold, design: .monospaced)).minimumScaleFactor(0.5).lineLimit(1)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(isBank ? "CARDHOLDER" : "MEMBER").font(.caption2).opacity(0.7)
                        Text(item.holder.isEmpty ? "—" : item.holder.uppercased()).font(.footnote.weight(.semibold)).lineLimit(1)
                    }
                    Spacer()
                    if isBank {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("EXPIRES").font(.caption2).opacity(0.7)
                            Text(item.expiry.isEmpty ? "—" : item.expiry).font(.footnote.weight(.semibold))
                        }
                    }
                }.padding(.top, 10)
            }
            .padding(20).foregroundStyle(.white)
        }
    }

    private var back: some View {
        base.overlay {
            VStack(alignment: .leading, spacing: 14) {
                Rectangle().fill(.black.opacity(0.75)).frame(height: 44).padding(.top, 24)
                HStack {
                    Spacer()
                    Text("CVV  \(reveal ? (item.cvv.isEmpty ? "—" : item.cvv) : "•••")")
                        .font(.system(.body, design: .monospaced).weight(.semibold)).foregroundStyle(.black)
                        .padding(.horizontal, 12).padding(.vertical, 6).background(.white.opacity(0.9), in: .rect(cornerRadius: 6))
                }.padding(.horizontal, 20)
                if !item.pin.isEmpty {
                    Text("PIN  \(reveal ? item.pin : "••••")").font(.system(.footnote, design: .monospaced)).foregroundStyle(.white).padding(.horizontal, 20)
                }
                Spacer()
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
        let color: Color = [.red, .red, .orange, .yellow, .green][s]
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { i in Capsule().fill(i < s ? color : Color.primary.opacity(0.15)).frame(height: 6) }
            Text(["Very weak", "Weak", "Fair", "Strong", "Very strong"][s]).font(.caption).foregroundStyle(.secondary).frame(minWidth: 80, alignment: .trailing).fixedSize()
        }
    }
}
