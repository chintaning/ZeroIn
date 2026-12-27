import SwiftUI

enum ZeroInUI {
    static let cardCornerRadius: CGFloat = 14
    static let heroCornerRadius: CGFloat = 18
    static let columnCornerRadius: CGFloat = 16

    static var hairlineBorder: Color {
        Color.primary.opacity(0.10)
    }

    static func canvasBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#08080A") : Color(hex: "#F6F6F8")
    }

    static func cardSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#16161A") : Color.white
    }

    static func columnSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#101013").opacity(0.85) : Color.white.opacity(0.85)
    }

    static func sidebarSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#111114").opacity(0.88) : Color.white.opacity(0.88)
    }

    static func bentoSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color(hex: "#111114").opacity(0.86) : Color.white.opacity(0.90)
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
            return Color.primary // Monochrome
        case .inProgress:
            return Color.primary.opacity(0.65)
        case .done:
            return Color.primary.opacity(0.8)
        }
    }
}

enum ZeroInMotion {
    /// Cubic ease-out (0% ease-in, 100% ease-out): cubic-bezier(0.0, 0.0, 0.0, 1.0)
    static let easeInCubic = Animation.timingCurve(0.0, 0.0, 0.0, 1.0, duration: 0.22)
    static let fastEaseInCubic = Animation.timingCurve(0.0, 0.0, 0.0, 1.0, duration: 0.15)
    static let panelEaseInCubic = Animation.timingCurve(0.0, 0.0, 0.0, 1.0, duration: 0.26)
}

struct TactileInteractiveModifier: ViewModifier {
    var hoverScale: CGFloat = 1.015
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered ? hoverScale : 1.0)
            .animation(ZeroInMotion.fastEaseInCubic, value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

struct TactileButtonStyle: ButtonStyle {
    var hoverScale: CGFloat = 1.02
    var pressScale: CGFloat = 0.965
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? pressScale : (isHovered ? hoverScale : 1.0))
            .animation(ZeroInMotion.fastEaseInCubic, value: configuration.isPressed)
            .animation(ZeroInMotion.fastEaseInCubic, value: isHovered)
            .onHover { hovering in
                isHovered = hovering
            }
    }
}

extension View {
    func tactileInteractive(hoverScale: CGFloat = 1.015) -> some View {
        modifier(TactileInteractiveModifier(hoverScale: hoverScale))
    }
}

struct AmbientBoardBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var gradientEndRadius: CGFloat = 680
    var bottomOpacityScale: Double = 1.0

    var body: some View {
        ZStack {
            ZeroInUI.canvasBackground(for: colorScheme)

            if let grainImage = GrainTexture.sharedTile {
                Image(nsImage: grainImage)
                    .resizable(resizingMode: .tile)
                    .opacity(colorScheme == .dark ? 0.035 : 0.025)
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
                .frame(width: 5.5, height: 5.5)
            Image(systemName: project.iconName)
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(project.name)
                .lineLimit(1)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(
            Capsule()
                .fill(Color.primary.opacity(0.07))
        )
    }
}

struct StyledMenuPillLabel: View {
    @Environment(\.colorScheme) private var colorScheme
    let title: String
    var symbol: String? = nil
    var symbolTint: Color = .secondary

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(symbolTint)
            }
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5.5)
        .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
        .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
        .contentShape(Capsule())
    }
}

struct StyledDatePickerPill: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding var selection: Date
    var includeTime: Bool = false

    @State private var isPresented = false

    private var labelText: String {
        if includeTime {
            return selection.formatted(date: .abbreviated, time: .shortened)
        }
        return selection.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        Button {
            isPresented.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: includeTime ? "calendar.badge.clock" : "calendar")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(labelText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(Capsule().fill(ZeroInUI.cardSurface(for: colorScheme)))
            .overlay(Capsule().strokeBorder(ZeroInUI.hairlineBorder, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(TactileButtonStyle())
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 10) {
                if !includeTime {
                    HStack(spacing: 6) {
                        quickDayButton("Today", days: 0)
                        quickDayButton("Tomorrow", days: 1)
                        quickDayButton("+1 Week", days: 7)
                    }
                }
                DatePicker(
                    "",
                    selection: $selection,
                    displayedComponents: includeTime ? [.date, .hourAndMinute] : [.date]
                )
                .datePickerStyle(.graphical)
                .labelsHidden()
            }
            .padding(12)
        }
    }

    private func quickDayButton(_ title: String, days: Int) -> some View {
        Button(title) {
            let today = Calendar.current.startOfDay(for: .now)
            selection = Calendar.current.date(byAdding: .day, value: days, to: today) ?? today
            isPresented = false
        }
        .buttonStyle(TactileButtonStyle())
        .font(.caption2.weight(.semibold))
        .foregroundStyle(.primary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4.5)
        .background(Capsule().fill(Color.primary.opacity(0.08)))
    }
}
