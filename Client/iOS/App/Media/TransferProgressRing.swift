import SwiftUI

enum TransferDirection {
    case upload, download

    var color: Color {
        if self == .upload { return .pink }
        // The standalone macOS renderer does not ship the iPhone asset catalog.
        #if os(macOS)
        return .green
        #else
        return Color("album_download")
        #endif
    }
}

struct TransferProgressRing: View {
    let direction: TransferDirection
    let fraction: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let origin = ContinuousClock.now

    static func phase(after elapsed: Duration) -> Angle {
        .degrees(360 * Double(elapsed.components.attoseconds) / 1e18 - 90)
    }

    var body: some View {
        ZStack {
            Circle().strokeBorder(direction.color.opacity(0.25), lineWidth: 2.5)
            if let fraction {
                arc(min(1, max(0, fraction)))
                    .rotationEffect(.degrees(-90))
            } else if reduceMotion {
                arc(0.32)
                    .rotationEffect(.degrees(-90))
            } else {
                TimelineView(.animation) { _ in
                    arc(0.32)
                        .rotationEffect(Self.phase(after: Self.origin.duration(to: .now)))
                        .transaction { $0.animation = nil }
                }
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func arc(_ end: Double) -> some View {
        Circle().inset(by: 1.25).trim(from: 0, to: end)
            .stroke(direction.color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
    }
}

struct TransferCountTitle: View {
    let direction: TransferDirection
    let title: String
    let phase: String
    let fraction: Double?
    var compact = false
    var activityOnly = false

    var body: some View {
        HStack(spacing: 6) {
            TransferProgressRing(direction: direction, fraction: activityOnly ? nil : fraction)
                .frame(width: compact ? 14 : 22, height: compact ? 14 : 22)
            Text(title).font(compact ? .caption.weight(.semibold) : .headline).monospacedDigit().lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(phase)
        .accessibilityValue([title, fraction?.formatted(.percent.precision(.fractionLength(0)))].compactMap { $0 }.joined(separator: L10n.text("，")))
    }
}
