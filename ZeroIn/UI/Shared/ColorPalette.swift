import SwiftUI

struct ProjectColorOption: Identifiable, Hashable, Sendable {
    let hex: String
    let name: String
    var id: String { hex }
}

enum ProjectPalette {
    static let options: [ProjectColorOption] = [
        ProjectColorOption(hex: "#3B82F6", name: "Blue"),
        ProjectColorOption(hex: "#6366F1", name: "Indigo"),
        ProjectColorOption(hex: "#8B5CF6", name: "Purple"),
        ProjectColorOption(hex: "#EC4899", name: "Pink"),
        ProjectColorOption(hex: "#EF4444", name: "Red"),
        ProjectColorOption(hex: "#F97316", name: "Orange"),
        ProjectColorOption(hex: "#EAB308", name: "Amber"),
        ProjectColorOption(hex: "#10B981", name: "Emerald"),
        ProjectColorOption(hex: "#06B6D4", name: "Cyan"),
        ProjectColorOption(hex: "#64748B", name: "Slate")
    ]

    static let defaultHex = "#3B82F6"

    static func nextColorHex(existingCount: Int) -> String {
        options[abs(existingCount) % options.count].hex
    }
}

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b, a: UInt64
        switch cleaned.count {
        case 3:
            (r, g, b, a) = ((int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17, 255)
        case 6:
            (r, g, b, a) = (int >> 16, int >> 8 & 0xFF, int & 0xFF, 255)
        case 8:
            (r, g, b, a) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (r, g, b, a) = (59, 130, 246, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}
