import SwiftUI
import TuberKit

struct RootView: View {
    @Environment(AppModel.self) private var model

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
            PartyView(parties: parties).environment(model)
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
                .buttonStyle(.borderedProminent)
                .fixedSize()
        }
    }
}

/// The car waits for whoever is new to give their name, and drives while Tuber is busy.
private struct SplashView: View {
    /// What Tuber is doing, or `nil` if it is waiting for a name.
    let activity: LocalizedStringKey?

    var body: some View {
        Page {
            TuberCar(isDriving: activity != nil).frame(width: 200)
            Text("Tuber").font(.largeTitle.bold())
            Text(activity ?? "Rides from your favorite people").foregroundStyle(.secondary).contentTransition(.opacity)
        } actions: {
            if activity == nil { NameForm() }
        }
        .animation(.smooth, value: activity)
    }
}

private struct NameForm: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        TextField("Your first name", text: $name)
            .textContentType(.givenName)
            .submitLabel(.done)
            .multilineTextAlignment(.center)
            .font(.title2)
            .padding()
            .glassEffect()
        ActionButton(title: "Continue") { await model.enter(as: trimmedName) }
            .buttonStyle(.borderedProminent)
            .disabled(trimmedName.isEmpty)
    }
}
