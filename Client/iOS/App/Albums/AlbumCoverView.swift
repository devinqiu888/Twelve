import SwiftUI

enum AlbumPaper {
    static let background = Color(light: (0.97, 0.96, 0.93), dark: (0.09, 0.10, 0.09))
    static let accent = Color(light: (0.15, 0.28, 0.22), dark: (0.70, 0.84, 0.72))
}

private extension Color {
    init(light: (Double, Double, Double), dark: (Double, Double, Double)) {
        self.init(uiColor: UIColor { traits in
            let (r, g, b) = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: r, green: g, blue: b, alpha: 1)
        })
    }
}

/// The unfilled album and the first-launch prints share the same landscape illustration.
struct AlbumLandscape: View {
    var dusk = false
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sky = dusk ? Color(red: 0.86, green: 0.67, blue: 0.47) : Color(red: 0.70, green: 0.80, blue: 0.72)
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(sky))
            let radius = min(w, h) * 0.13
            context.fill(Path(ellipseIn: CGRect(x: w * 0.72 - radius, y: h * 0.29 - radius,
                                                width: 2 * radius, height: 2 * radius)),
                         with: .color(Color(red: 1, green: 0.88, blue: 0.64)))
            func ridge(_ points: [(CGFloat, CGFloat)], _ color: Color) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h))
                for (x, y) in points { path.addLine(to: CGPoint(x: x * w, y: y * h)) }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
            ridge([(0,0.70),(0.18,0.48),(0.25,0.53),(0.40,0.30),(0.58,0.58),(0.73,0.42),(1,0.63)],
                  dusk ? .init(red: 0.66, green: 0.46, blue: 0.35) : .init(red: 0.46, green: 0.61, blue: 0.51))
            ridge([(0,0.72),(0.17,0.62),(0.36,0.74),(0.62,0.57),(0.72,0.61),(1,0.43)],
                  dusk ? .init(red: 0.49, green: 0.33, blue: 0.26) : .init(red: 0.26, green: 0.46, blue: 0.39))
            ridge([(0,0.59),(0.23,0.68),(0.43,0.84),(0.66,0.79),(0.82,0.85),(1,0.69)],
                  dusk ? .init(red: 0.34, green: 0.24, blue: 0.21) : .init(red: 0.14, green: 0.32, blue: 0.28))
        }.accessibilityHidden(true)
    }
}

struct AlbumPrints: View {
    var body: some View {
        ZStack {
            print(dusk: true).rotationEffect(.degrees(-13)).offset(x: -36, y: -8)
            print(dusk: false).rotationEffect(.degrees(7)).offset(x: 28, y: 10)
        }
        .frame(maxWidth: .infinity).frame(height: 215)
        .accessibilityHidden(true)
    }

    private func print(dusk: Bool) -> some View {
        AlbumLandscape(dusk: dusk)
            .frame(width: 152, height: 122)
            .padding(7).padding(.bottom, 12)
            .background(Color(white: 0.98))
            .shadow(color: .black.opacity(0.16), radius: 5, y: 4)
    }
}

struct AlbumCoverView: View {
    let album: Album
    @ObservedObject var library: AlbumLibrary
    @State private var image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let image { Image(uiImage: image).resizable().scaledToFill() }
                    else { AlbumLandscape(dusk: album.id.shared) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(album.title).font(.headline)
                    .lineLimit(2).foregroundStyle(.primary)
                Label(album.id.shared ? "好友分享" : "我拥有的",
                      systemImage: album.id.shared ? "person.2" : "person")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: library.coverRevision.uuidString + (album.mediaVersion ?? "")) {
            if let cached = library.cachedCover(for: album),
               let data = await library.service.thumbnail(cached, album: album.id), !Task.isCancelled {
                image = UIImage(data: data)
            }
            do {
                let item = try await library.fetchCover(for: album)
                try Task.checkCancellation()
                guard let item else { image = nil; return }
                if let data = await library.service.thumbnail(item, album: album.id), !Task.isCancelled {
                    image = UIImage(data: data)
                }
            } catch { /* Keep the cached cover available offline. */ }
        }
    }
}
