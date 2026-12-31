import SwiftUI
import UIKit

enum TuberStyle {
    static let onPrimary = color(0xF8FAFF)
    static let canvas = adaptive(0xF4F5F7, 0x15181E)
    static let panel = adaptive(0xFFFFFF, 0x1F242C)
    static let field = adaptive(0xE9EDF2, 0x292F39)
    static let muted = adaptive(0x4C5766, 0xB5BFCE)
    static let secondaryTint = adaptive(0x98A4B6, 0x748199)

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
