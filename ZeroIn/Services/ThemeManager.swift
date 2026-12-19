import AppKit
import Foundation
import Observation
import SwiftUI

enum AppAppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Auto"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

@Observable
@MainActor
final class ThemeManager {
    static let shared = ThemeManager()

    private enum Key {
        static let appearanceMode = "zeroin.theme.appearanceMode"
    }

    static let purpleHex = "#4E2BCD"
    static let purpleLightHex = "#6B46E5"

    private let userDefaults: UserDefaults

    var appearanceMode: AppAppearanceMode {
        didSet {
            userDefaults.set(appearanceMode.rawValue, forKey: Key.appearanceMode)
            applySystemWindowAppearance()
        }
    }

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        let savedMode = userDefaults.string(forKey: Key.appearanceMode) ?? AppAppearanceMode.system.rawValue
        self.appearanceMode = AppAppearanceMode(rawValue: savedMode) ?? .system
    }

    var accentHex: String {
        Self.purpleHex
    }

    var accentColor: Color {
        Color(hex: Self.purpleHex)
    }

    var accentHeroGradient: LinearGradient {
        LinearGradient(
            colors: [Color(hex: "#4E2BCD"), Color(hex: "#6B46E5")],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    func applySystemWindowAppearance() {
        NSApp.appearance = appearanceMode.nsAppearance
    }
}
