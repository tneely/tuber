import SwiftUI
import TuberKit

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var appearance = AppAppearance()

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.screen {
            case .loading, .linking, .welcome: SplashView(activity: model.screen.activity)
            case .unavailable(let error): UnavailableView(error: error)
            case .party(let parties): PartyScreen(parties: parties)
            }
        }
        // SwiftUI closes a sheet to make room for this. If the sheet had one as well, both would close.
        .alert(model.problem?.localizedDescription ?? "", isPresented: $model.hasProblem, presenting: model.problem) { _ in
        } message: { problem in
            Text((problem as? any LocalizedError)?.recoverySuggestion ?? "")
        }
        .environment(appearance)
        .tint(appearance.theme.accent)
    }
}

extension AppModel.Screen {
    fileprivate var activity: LocalizedStringKey? {
        switch self {
        case .loading: "Warming up…"
        case .linking: "Joining the party…"
        case .unavailable, .welcome, .party: nil
        }
    }
}

extension AppModel {
    fileprivate var hasProblem: Bool {
        get { problem != nil }
        set { if !newValue { problem = nil } }
    }
}

private struct PartyScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(AppAppearance.self) private var appearance
    let parties: Parties
    @State private var isShowingParties = false

    var body: some View {
        let session = parties.current
        ZStack {
            // Someone whose party has left in the meantime may still have a ride to take back.
            if session.others.isEmpty, session.phase.ride == nil {
                LinkView(session: session, isOnlyParty: parties.all.count == 1) { isShowingParties = true }
            } else {
                RideView(session: session, parties: parties) { isShowingParties = true }
            }
        }
        // What someone was typing or looking at in one party has no place in another.
        .id(session.id)
        .sheet(isPresented: $isShowingParties) {
            // Passed on explicitly, because the sheet outlives this view when the last party ends.
            PartyView(parties: parties).environment(model).environment(appearance)
        }
    }
}

private struct UnavailableView: View {
    @Environment(AppModel.self) private var model
    let error: CloudError

    var body: some View {
        ContentUnavailableView {
            Label(error.localizedDescription, systemImage: "icloud.slash")
        } description: {
            Text(error.recoverySuggestion ?? "")
        } actions: {
            ActionButton(title: "Try again") { await model.start() }
                .frame(maxWidth: 220)
        }
        .background(TuberStyle.canvas.ignoresSafeArea())
    }
}

/// The car waits for whoever is new to give their name, and drives while Tuber is busy.
private struct SplashView: View {
    @Environment(AppAppearance.self) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// What Tuber is doing, or `nil` if it is waiting for a name.
    let activity: LocalizedStringKey?

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                identity
                if activity == nil { NameForm() }
            }
            .frame(maxWidth: TuberStyle.contentWidth)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .scrollBounceBehavior(.basedOnSize)
        .scrollDismissesKeyboard(.interactively)
        .background(TuberStyle.canvas.ignoresSafeArea())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: activity)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 24) {
            TuberCar(isDriving: activity != nil).frame(width: 164)
            VStack(alignment: .leading, spacing: 6) {
                Text("Tuber")
                    .font(.system(.largeTitle, design: .rounded, weight: .heavy))
                    .accessibilityAddTraits(.isHeader)
                Text(activity ?? "Rides from your favorite people")
                    .font(.title3)
                    .contentTransition(.opacity)
            }
        }
        .foregroundStyle(TuberStyle.onPrimary)
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appearance.theme.primary, in: .rect(cornerRadius: 24))
    }
}

private struct NameForm: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Your first name").font(.subheadline.weight(.semibold)).accessibilityHidden(true)
            TextField("Your first name", text: $name, prompt: Text(verbatim: ""))
                .textContentType(.givenName)
                .submitLabel(.done)
                .tuberField()
            ActionButton(title: "Continue", symbol: "arrow.right") { await model.enter(as: trimmedName) }
                .disabled(trimmedName.isEmpty)
                .padding(.top, 4)
        }
    }
}
