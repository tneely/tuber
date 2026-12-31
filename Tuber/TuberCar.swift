import SwiftUI

/// The mark idles while Tuber is loading or joining a party.
struct TuberCar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isDriving = false

    var body: some View {
        let moves = isDriving && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moves)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            Image("TuberMark")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .offset(y: moves ? CGFloat(sin(time * 9) * 2) : 0)
        }
        .accessibilityHidden(true)
    }
}
