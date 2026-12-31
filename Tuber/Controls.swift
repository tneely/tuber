import SwiftUI
import TuberKit
import UserNotifications

/// A button for something that takes a moment and might not work.
struct ActionButton: View {
    @Environment(AppModel.self) private var model
    let title: LocalizedStringKey
    var symbol: String?
    var appearance = ActionAppearance.primary
    /// Where a form keeps what went wrong, to show it by itself. The alert for everything else would close the form.
    var problem: Binding<(any Error)?>?
    let action: () async throws -> Void
    @State private var isBusy = false

    var body: some View {
        @Bindable var model = model
        let problem = problem ?? $model.problem
        Button {
            isBusy = true
            // SwiftUI misses a problem that turns up while a sheet slides in, and then wouldn't show the next one either.
            problem.wrappedValue = nil
            Task {
                do {
                    try await action()
                } catch {
                    problem.wrappedValue = error
                    await announce(error)
                }
                isBusy = false
            }
        } label: {
            Group {
                if let symbol {
                    Label(title, systemImage: symbol)
                } else {
                    Text(title)
                }
            }
            .opacity(isBusy ? 0 : 1)
            .overlay {
                if isBusy { ProgressView().tint(TuberStyle.muted) }
            }
        }
        .disabled(isBusy)
        .modifier(appearance)
    }

    /// Whoever has put the phone away by now believes that it worked.
    private func announce(_ problem: any Error) async {
        guard UIApplication.shared.applicationState == .background else { return }
        let content = UNMutableNotificationContent()
        content.title = problem.localizedDescription
        content.body = "That may not have gone through. Open Tuber to check."
        content.sound = .default
        content.interruptionLevel = .timeSensitive
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "problem", content: content, trigger: nil))
    }
}

enum ActionAppearance: ViewModifier {
    case primary, secondary, quiet

    func body(content: Content) -> some View {
        let button = content.buttonBorderShape(.capsule).controlSize(.extraLarge).buttonSizing(.flexible).fontWeight(.semibold)
        switch self {
        case .primary:
            button.modifier(PrimaryButton())
        case .secondary:
            button.modifier(SecondaryButton())
        case .quiet:
            button.buttonStyle(QuietButton())
        }
    }
}

private struct PrimaryButton: ViewModifier {
    @Environment(AppAppearance.self) private var appearance
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.buttonStyle(.borderedProminent)
            .tint(appearance.theme.primary)
            .foregroundStyle(isEnabled ? TuberStyle.onPrimary : TuberStyle.muted)
    }
}

struct SecondaryButton: ViewModifier {
    @Environment(AppAppearance.self) private var appearance
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content.buttonStyle(.bordered)
            .tint(TuberStyle.secondaryTint)
            .foregroundStyle(isEnabled ? appearance.theme.accent : TuberStyle.muted)
    }
}

private struct QuietButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(TuberStyle.muted)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(.rect)
            .opacity(isEnabled && !configuration.isPressed ? 1 : 0.5)
    }
}

/// Side by side, unless one of the titles would have to wrap.
struct ButtonRow<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            FairShares { buttons }
            VStack(spacing: 8) { buttons }
        }
    }
}

/// Splits a row evenly, except that whoever needs more than an equal share gets it. A stack would let them wrap instead.
private struct FairShares: Layout {
    private let spacing: CGFloat = 8

    private func widths(of subviews: Subviews, in total: CGFloat?) -> [CGFloat] {
        var widths = subviews.map { $0.sizeThatFits(.unspecified).width }
        guard let total else { return widths }
        var rest = total - spacing * CGFloat(subviews.count - 1)
        for (served, index) in widths.indices.sorted(by: { widths[$0] > widths[$1] }).enumerated() {
            widths[index] = max(widths[index], rest / CGFloat(subviews.count - served))
            rest -= widths[index]
        }
        return widths
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = widths(of: subviews, in: proposal.width)
        let heights = zip(subviews, widths).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }
        return CGSize(width: widths.reduce(spacing * CGFloat(subviews.count - 1), +), height: heights.max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        for (subview, width) in zip(subviews, widths(of: subviews, in: bounds.width)) {
            subview.place(at: CGPoint(x: x, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
            x += width + spacing
        }
    }
}

/// Content in the middle, with actions that join the scroll view at accessibility sizes.
struct Page<Content: View, Actions: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                content
                if typeSize.isAccessibilitySize { actions }
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: TuberStyle.contentWidth)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .actionBar(visible: !typeSize.isAccessibilitySize) { actions }
        .background(TuberStyle.canvas.ignoresSafeArea())
    }
}

/// Explains what a missing permission breaks, and leads to where it can be fixed.
struct SettingsPrompt: View {
    @Environment(\.openURL) private var openURL
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        Button {
            openURL(URL(string: UIApplication.openSettingsURLString)!)
        } label: {
            Label {
                VStack(alignment: .leading) {
                    Text(title).fontWeight(.medium)
                    Text("Open Settings").foregroundStyle(.tint)
                }
            } icon: {
                Image(systemName: symbol)
                    .foregroundStyle(.tint)
            }
            .font(.subheadline)
            .frame(minHeight: 44, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }
}
