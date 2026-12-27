import SwiftUI

enum ZeroInUI {
    static let cardCornerRadius: CGFloat = 16
    static let heroCornerRadius: CGFloat = 20
    static let columnCornerRadius: CGFloat = 18

    static var hairlineBorder: Color {
        Color.white.opacity(0.18)
    }

    static func specularRim(for colorScheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.34 : 0.72),
                Color.white.opacity(colorScheme == .dark ? 0.08 : 0.22),
                Color.white.opacity(colorScheme == .dark ? 0.16 : 0.42)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func canvasBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.black.opacity(0.28) : Color.white.opacity(0.32)
    }

    static func cardSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.55)
    }

    static func columnSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.45)
    }

    static func sidebarSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.50)
    }

    static func bentoSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark ? Color.white.opacity(0.07) : Color.white.opacity(0.52)
    }

    static var subtleSurface: Color {
        Color.primary.opacity(0.06)
    }

    static var elevatedCardBackground: Color {
        Color.clear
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

struct WindowGlassConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                window.isOpaque = false
                window.backgroundColor = .clear
                window.titlebarAppearsTransparent = true
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                window.isOpaque = false
                window.backgroundColor = .clear
                window.titlebarAppearsTransparent = true
            }
        }
    }
}

struct GlassContainer<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat = 12, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    var state: NSVisualEffectView.State = .active

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
    }
}

extension View {
    @ViewBuilder
    func liquidGlass<S: InsettableShape>(in shape: S, interactive: Bool = false, tint: Color? = nil) -> some View {
        if #available(macOS 26.0, *) {
            let base = Glass.regular
            let tinted = tint.map { base.tint($0) } ?? base
            let finalGlass = interactive ? tinted.interactive() : tinted
            self.glassEffect(finalGlass, in: shape)
        } else {
            self
                .background(shape.fill(.ultraThinMaterial))
                .overlay(shape.strokeBorder(Color.white.opacity(0.20), lineWidth: 1))
        }
    }

    func liquidGlassCard(
        cornerRadius: CGFloat = ZeroInUI.cardCornerRadius,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        liquidGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous), interactive: interactive, tint: tint)
    }

    func liquidGlassCapsule(interactive: Bool = true, tint: Color? = nil) -> some View {
        liquidGlass(in: Capsule(), interactive: interactive, tint: tint)
    }

    func liquidGlassCircle(interactive: Bool = true, tint: Color? = nil) -> some View {
        liquidGlass(in: Circle(), interactive: interactive, tint: tint)
    }
}

struct AmbientBoardBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var gradientEndRadius: CGFloat = 680
    var bottomOpacityScale: Double = 1.0

    var body: some View {
        ZStack {
            WindowGlassConfigurator()
                .allowsHitTesting(false)

            VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)

            (colorScheme == .dark ? Color.black.opacity(0.14) : Color.white.opacity(0.12))

            RadialGradient(
                colors: [
                    Color.white.opacity(colorScheme == .dark ? 0.08 : 0.30),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 20,
                endRadius: gradientEndRadius
            )
            .allowsHitTesting(false)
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
        .liquidGlassCapsule(interactive: false, tint: accent.opacity(0.14))
    }
}

struct ProjectBadge: View {
    let project: Project

    var body: some View {
        HStack(spacing: 4) {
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
        .liquidGlassCapsule(interactive: false)
    }
}
