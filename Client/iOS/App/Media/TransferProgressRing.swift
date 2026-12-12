import SwiftUI

/// Visual only; each caller supplies the transfer phase and VoiceOver value.
struct TransferProgressRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().strokeBorder(.secondary.opacity(0.25), lineWidth: 2.5)
            if fraction > 0 {
                Circle().inset(by: 1.25)
                    .trim(from: 0, to: min(1, fraction))
                    .stroke(.tint, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}
