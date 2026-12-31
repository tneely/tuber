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

    /// Not on the main actor, because SwiftUI also resolves colors on other threads while it animates.
    nonisolated static func adaptive(_ light: UInt32, _ dark: UInt32) -> Color {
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

    /// Actions that stay in reach while everything else scrolls behind them.
    func actionBar(visible: Bool = true, @ViewBuilder _ actions: () -> some View) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if visible {
                VStack(spacing: 12, content: actions)
                    .frame(maxWidth: TuberStyle.contentWidth)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                    .background(TuberStyle.canvas)
            }
        }
    }

    /// Says what went wrong, until someone has read about it.
    func problemAlert(_ problem: Binding<(any Error)?>) -> some View {
        let isPresented = Binding { problem.wrappedValue != nil } set: { if !$0 { problem.wrappedValue = nil } }
        let title = problem.wrappedValue?.localizedDescription ?? ""
        return alert(title, isPresented: isPresented, presenting: problem.wrappedValue) { _ in
        } message: { problem in
            Text((problem as? any LocalizedError)?.recoverySuggestion ?? "")
        }
    }

    /// Stops taking in more than Tuber would keep.
    func limit(_ text: Binding<String>, to length: Int) -> some View {
        onChange(of: text.wrappedValue) { if $1.count > length { text.wrappedValue = String($1.prefix(length)) } }
    }
}

struct TuberList<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        List {
            Group { content }.listRowBackground(TuberStyle.panel)
        }
        .listStyle(.insetGrouped)
        .labeledContentStyle(RoomyLabeledContentStyle())
        .scrollContentBackground(.hidden)
        .background(TuberStyle.canvas.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Moves the content below the label once the text is too large for both to share a line.
private struct RoomyLabeledContentStyle: LabeledContentStyle {
    @Environment(\.dynamicTypeSize) private var typeSize

    func makeBody(configuration: Configuration) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(alignment: .leading) {
                configuration.label
                configuration.content.foregroundStyle(TuberStyle.muted)
            }
        } else {
            LabeledContent {
                configuration.content.multilineTextAlignment(.trailing)
            } label: {
                configuration.label
            }
            .labeledContentStyle(.automatic)
        }
    }
}
