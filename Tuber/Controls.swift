import SwiftUI
import TuberKit
import UserNotifications

/// A button for something that takes a moment and might not work.
struct ActionButton: View {
    @Environment(AppModel.self) private var model
    let title: LocalizedStringKey
    var symbol: String?
    var appearance = ActionAppearance.primary
    let action: () async throws -> Void
    @State private var isBusy = false

    var body: some View {
        Button {
            isBusy = true
            // SwiftUI misses a problem that turns up while a sheet slides in, and then wouldn't show the next one either.
            model.problem = nil
            Task {
                await model.attempt(action)
                isBusy = false
                await announceProblem()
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
            .frame(maxWidth: .infinity, minHeight: appearance == .quiet ? 44 : nil)
            .contentShape(.rect)
        }
        .disabled(isBusy)
        .modifier(appearance)
    }

    /// Whoever has put the phone away by now believes that it worked.
    private func announceProblem() async {
        guard let problem = model.problem, UIApplication.shared.applicationState == .background else { return }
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
        let button = content.buttonBorderShape(.capsule).controlSize(.extraLarge).fontWeight(.semibold)
        switch self {
        case .primary:
            button.modifier(PrimaryButton())
        case .secondary:
            button.modifier(SecondaryButton())
        case .quiet:
            button.buttonStyle(.plain).foregroundStyle(TuberStyle.muted)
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

/// Side by side, unless the text is too large for that.
struct ButtonRow<Buttons: View>: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ViewBuilder let buttons: Buttons

    var body: some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 8) { buttons }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
        }
    }
}

/// Content in the middle, which scrolls if it doesn't fit, above actions that are always in reach.
struct Page<Content: View, Actions: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 20) { content }
                .multilineTextAlignment(.center)
                .frame(maxWidth: TuberStyle.contentWidth)
                .padding(24)
                .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 12) { actions }
                .frame(maxWidth: TuberStyle.contentWidth)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .background(TuberStyle.canvas)
        }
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
