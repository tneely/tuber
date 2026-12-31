import SwiftUI
import UIKit

enum TuberStyle {
    static let cream = color(0xFFF0C9)
    static let canvas = adaptive(0xFAF6EB, 0x111729)
    static let panel = adaptive(0xFFFDF5, 0x1C2540)
    static let field = adaptive(0xF1EBDD, 0x2B3654)
    static let muted = adaptive(0x505B70, 0xBBC7E6)

    static let contentWidth: CGFloat = 440
    static let title = Font.system(.title, design: .rounded, weight: .bold)

    static func color(_ value: UInt32) -> Color { Color(uiColor: rgb(value)) }

    static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            rgb(traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    private nonisolated static func rgb(_ value: UInt32) -> UIColor {
        let red = CGFloat((value >> 16) & 255) / 255
        let green = CGFloat((value >> 8) & 255) / 255
        let blue = CGFloat(value & 255) / 255
        return UIColor(red: red, green: green, blue: blue, alpha: 1)
    }
}

extension View {
    func tuberField() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 48)
            .background(TuberStyle.field, in: .rect(cornerRadius: 14))
    }

    func tuberList() -> some View {
        listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(TuberStyle.canvas.ignoresSafeArea())
    }
}
