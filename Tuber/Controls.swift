import SwiftUI
import TuberKit
import UserNotifications

/// A button for something that takes a moment and might not work.
struct ActionButton: View {
    @Environment(AppModel.self) private var model
    let title: LocalizedStringKey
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
            Text(title)
                .opacity(isBusy ? 0 : 1)
                .overlay { if isBusy { ProgressView() } }
                .frame(maxWidth: .infinity)
        }
        .disabled(isBusy)
        .buttonBorderShape(.capsule)
        .controlSize(.extraLarge)
        .fontWeight(.semibold)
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

/// Side by side, unless the text is too large for that.
struct ButtonRow<Buttons: View>: View {
    @ViewBuilder let buttons: Buttons

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // Each gets half of the width, which can be a little too narrow for the longer one.
            HStack { buttons }.lineLimit(1).minimumScaleFactor(0.7)
            VStack { buttons }
        }
    }
}

/// Content in the middle, which scrolls if it doesn't fit, above actions that are always in reach.
struct Page<Content: View, Actions: View>: View {
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        ScrollView {
            VStack(spacing: 12) { content }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(24)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaBar(edge: .bottom) {
            VStack(spacing: 12) { actions }.padding(24)
        }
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
            }
            .font(.subheadline)
        }
        .buttonStyle(.plain)
    }
}
