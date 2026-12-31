import SwiftUI
import UIKit

enum TuberTheme: String, CaseIterable, Identifiable {
    case cobalt, terracotta, pine, plum

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .cobalt: "Cobalt"
        case .terracotta: "Terracotta"
        case .pine: "Lone Pine"
        case .plum: "Plum"
        }
    }

    var iconName: String? { self == .cobalt ? nil : "AppIcon" + rawValue.capitalized }

    var primary: Color { TuberStyle.color(colors.primary) }
    var accent: Color { TuberStyle.adaptive(colors.primary, colors.darkAccent) }

    private var colors: (primary: UInt32, darkAccent: UInt32) {
        switch self {
        case .cobalt: (0x254DC2, 0xAAC0FF)
        case .terracotta: (0xA34627, 0xFFC0A5)
        case .pine: (0x00693E, 0xA7D8BD)
        case .plum: (0x714781, 0xDBB9EB)
        }
    }
}

@Observable
final class AppAppearance {
    private static let themeKey = "theme"

    let canChangeIcon: Bool
    private(set) var theme: TuberTheme
    private(set) var isChanging = false

    init() {
        let app = UIApplication.shared
        canChangeIcon = app.supportsAlternateIcons
        if canChangeIcon {
            // iOS remembers the alternate icon across launches.
            theme = TuberTheme.allCases.first { $0.iconName == app.alternateIconName } ?? .cobalt
        } else {
            theme = UserDefaults.standard.string(forKey: Self.themeKey).flatMap(TuberTheme.init(rawValue:)) ?? .cobalt
        }
    }

    func select(_ next: TuberTheme) async throws {
        guard !isChanging, next != theme else { return }
        isChanging = true
        defer { isChanging = false }

        if canChangeIcon {
            try await UIApplication.shared.setAlternateIconName(next.iconName)
        } else {
            UserDefaults.standard.set(next.rawValue, forKey: Self.themeKey)
        }
        theme = next
    }
}
