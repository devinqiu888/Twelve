import AppKit
import SwiftUI

@main
struct VerifyTransferColors {
    @MainActor static func main() throws {
        _ = NSApplication.shared
        for scheme: ColorScheme in [.light, .dark] {
            for progress: Double? in [0.6, nil] {
                let content = VStack(spacing: 8) {
                    TransferProgressRing(direction: .upload, fraction: progress).frame(width: 22, height: 22)
                    TransferProgressRing(direction: .download, fraction: progress).frame(width: 22, height: 22)
                }
                .padding(4)
                .environment(\.colorScheme, scheme)
                let renderer = ImageRenderer(content: content)
                renderer.scale = 3
                guard let image = renderer.cgImage else { fatalError("Could not render the progress rings") }
                let pixels = NSBitmapImageRep(cgImage: image)
                var pink = [0, 0], green = [0, 0]
                for y in 0..<pixels.pixelsHigh {
                    for x in 0..<pixels.pixelsWide {
                        guard let color = pixels.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.7 else { continue }
                        let (r, g, b) = (color.redComponent, color.greenComponent, color.blueComponent)
                        let row = y / (pixels.pixelsHigh / 2)
                        if r > g + 0.3, r > b, b > g + 0.05 { pink[row] += 1 }
                        if g > r + 0.2, g > b + 0.2 { green[row] += 1 }
                    }
                }
                precondition(pink[0] > 40 && pink[1] == 0, "Upload must render pink on its own row: \(pink)")
                precondition(green[1] > 40 && green[0] == 0, "Download must render green on its own row: \(green)")
            }
        }
        print("Verified independent pink upload and green download arcs, determinate and waiting, light and dark.")
    }
}
