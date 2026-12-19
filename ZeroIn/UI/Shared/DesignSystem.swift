import SwiftUI

enum ZeroInUI {
    static let cardCornerRadius: CGFloat = 14
    static let heroCornerRadius: CGFloat = 18
    static let columnCornerRadius: CGFloat = 16

    static var hairlineBorder: Color {
        Color.primary.opacity(0.08)
    }

    static func canvasBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#0D1117") : Color(hex: "#F4F6FB")
    }

    static func cardSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#1B212E") : Color.white
    }

    static func columnSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#121721").opacity(0.58) : Color.white.opacity(0.60)
    }

    static func sidebarSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#161B24").opacity(0.62) : Color.white.opacity(0.64)
    }

    static func bentoSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#161B24").opacity(0.64) : Color.white.opacity(0.66)
    }

    static var subtleSurface: Color {
        Color(nsColor: .controlBackgroundColor)
    }

    static var elevatedCardBackground: Color {
        Color(nsColor: .windowBackgroundColor)
    }

    static func columnAccent(for status: TaskStatus) -> Color {
        switch status {
        case .todo:
            return Color(hex: "#7C3AED") // Purple
        case .inProgress:
            return Color(hex: "#0EA5E9") // Sky Blue
        case .done:
            return Color(hex: "#10B981") // Emerald
        }
    }
}

struct AmbientBoardBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ThemeManager.self) private var themeManager

    var gradientEndRadius: CGFloat = 680
    var bottomOpacityScale: Double = 1.0

    var body: some View {
        ZStack {
            ZeroInUI.canvasBackground(for: colorScheme)

            LinearGradient(
                colors: [
                    Color.clear,
                    Color.clear,
                    themeManager.accentColor.opacity((colorScheme == .dark ? 0.16 : 0.10) * bottomOpacityScale)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            RadialGradient(
                colors: [
                    themeManager.accentColor.opacity((colorScheme == .dark ? 0.22 : 0.14) * bottomOpacityScale),
                    Color.clear
                ],
                center: .bottom,
                startRadius: 20,
                endRadius: gradientEndRadius
            )

            if let grainImage = GrainTexture.sharedTile {
                Image(nsImage: grainImage)
                    .resizable(resizingMode: .tile)
                    .opacity(colorScheme == .dark ? 0.05 : 0.035)
                    .blendMode(.overlay)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }
}

private enum GrainTexture {
    static let sharedTile: NSImage? = makeTile(size: 128)

    private static func makeTile(size: Int) -> NSImage? {
        let count = size * size
        var bytes = [UInt8](repeating: 0, count: count)
        var seed: UInt64 = 0x5EED_CAFE_1234_5678
        for i in 0..<count {
            // Deterministic xorshift64 for crisp fine grain
            seed ^= seed << 13
            seed ^= seed >> 7
            seed ^= seed << 17
            bytes[i] = UInt8(truncatingIfNeeded: seed)
        }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cgImage = CGImage(
                width: size,
                height: size,
                bitsPerComponent: 8,
                bitsPerPixel: 8,
                bytesPerRow: size,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
              ) else {
            return nil
        }

        return NSImage(cgImage: cgImage, size: NSSize(width: size, height: size))
    }
}

struct SegmentedProgressTicks: View {
    let progress: Double
    var count: Int = 28
    var filledColor: Color = .white
    var emptyColor: Color = .white.opacity(0.28)

    var body: some View {
        HStack(spacing: 3) {
            let filledTicks = Int((max(0, min(1, progress)) * Double(count)).rounded())
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index < filledTicks ? filledColor : emptyColor)
                    .frame(width: 3, height: 14)
            }
        }
    }
}

struct StatusPill: View {
    let status: TaskStatus

    private var accent: Color {
        ZeroInUI.columnAccent(for: status)
    }

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(accent)
                .frame(width: 5.5, height: 5.5)
            Text(status.title)
                .font(.caption2.weight(.semibold))
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(accent.opacity(0.13))
        )
    }
}

struct ProjectBadge: View {
    let project: Project

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Color(hex: project.colorHex))
                .frame(width: 6, height: 6)
            Text(project.name)
                .lineLimit(1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(Color(hex: project.colorHex))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(Color(hex: project.colorHex).opacity(0.13))
        )
    }
}
