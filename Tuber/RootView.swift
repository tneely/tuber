import SwiftUI
import TuberKit

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Group {
            switch model.screen {
            case .loading: ProgressView()
            case .linking: ProgressView("Linking…")
            case .unavailable(let error): UnavailableView(error: error)
            case .welcome: WelcomeView()
            // Someone whose party has left in the meantime may still have a request to take back.
            case .party(let session) where session.others.isEmpty && session.phase.ride == nil: LinkView(session: session)
            case .party(let session): RideView(session: session)
            }
        }
        // SwiftUI closes a sheet to make room for this. If the sheet had one as well, both would close.
        .alert(model.problem?.localizedDescription ?? "", isPresented: $model.hasProblem, presenting: model.problem) { _ in
        } message: { problem in
            Text((problem as? any LocalizedError)?.recoverySuggestion ?? "")
        }
    }
}

extension AppModel {
    fileprivate var hasProblem: Bool {
        get { problem != nil }
        set { if !newValue { problem = nil } }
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

private struct WelcomeView: View {
    @Environment(AppModel.self) private var model
    @State private var name = ""

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Page {
            Text(verbatim: "🥔").font(.system(size: 120))
            Text("Tuber").font(.largeTitle.bold())
            Text("Rides from your favorite people").foregroundStyle(.secondary)
        } actions: {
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
}
