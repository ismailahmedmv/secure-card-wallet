import SwiftUI
import UIKit

struct AppIconOption: Identifiable, Hashable {
    let id: String          // preview asset suffix
    let iconName: String?   // nil = primary (Midnight)
    let colors: [Color]
    static let all: [AppIconOption] = [
        .init(id: "Midnight", iconName: nil, colors: [Color(hex: 0x1C2140), Color(hex: 0x04050A)]),
        .init(id: "Ocean", iconName: "AppIcon-Ocean", colors: [Color(hex: 0x3D6BFF), Color(hex: 0x0B1A5E)]),
        .init(id: "Emerald", iconName: "AppIcon-Emerald", colors: [Color(hex: 0x16C79A), Color(hex: 0x064E3B)]),
        .init(id: "Sunset", iconName: "AppIcon-Sunset", colors: [Color(hex: 0xFF9A3D), Color(hex: 0xB3245B)]),
        .init(id: "Rose", iconName: "AppIcon-Rose", colors: [Color(hex: 0xFF6FB0), Color(hex: 0x7A1050)]),
        .init(id: "Graphite", iconName: "AppIcon-Graphite", colors: [Color(hex: 0x9AA0A8), Color(hex: 0x23262B)]),
        .init(id: "Aurora", iconName: "AppIcon-Aurora", colors: [Color(hex: 0x7C3AED), Color(hex: 0x0E7490)]),
        .init(id: "Gold", iconName: "AppIcon-Gold", colors: [Color(hex: 0xF7C948), Color(hex: 0x7A4A0E)]),
    ]
}

struct AppIconPicker: View {
    @State private var current: String? = UIApplication.shared.alternateIconName
    @State private var error: String?
    @Environment(\.dynamicTypeSize) private var textSize
    private var columns: [GridItem] { [GridItem(.adaptive(minimum: textSize.isAccessibilitySize ? 100 : 84), spacing: 18)] }   // room for the names in large text

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 22) {
                ForEach(AppIconOption.all) { option in
                    Button { select(option) } label: {
                        VStack(spacing: 8) {
                            Image("IconPreview-\(option.id)").resizable().scaledToFit()
                                .frame(width: 76, height: 76)
                                .clipShape(.panel)
                                .overlay(RoundedRectangle(cornerRadius: 20).stroke(current == option.iconName ? Ink.link : .clear, lineWidth: 3).padding(-5))
                                .shadow(color: option.colors[0].opacity(0.5), radius: 10, y: 6)
                            Text(option.id).font(.footnote.weight(current == option.iconName ? .semibold : .regular)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.5)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("icon.\(option.id)")
                    .accessibilityAddTraits(current == option.iconName ? .isSelected : [])
                }
            }
            .padding(24)
            if let error { Text(error).font(.footnote).foregroundStyle(.warning).padding(.horizontal) }
        }
        .background(AppBackground())
        .navigationTitle("App Icon")
    }

    private func select(_ option: AppIconOption) {
        guard UIApplication.shared.supportsAlternateIcons, current != option.iconName else { return }
        UIApplication.shared.setAlternateIconName(option.iconName) { err in
            Task { @MainActor in
                if let err { error = err.localizedDescription } else { current = option.iconName; error = nil }
            }
        }
    }
}
