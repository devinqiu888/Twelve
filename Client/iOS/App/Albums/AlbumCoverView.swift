import SwiftUI

enum AlbumPaper {
    static let background = Color("album_paper")
    static let accent = Color("album_accent")
    static let onAccent = Color("album_on_accent")
    static let ink = Color("album_ink")
    static let muted = Color("album_muted")
    static let panel = Color("album_panel")
    static let tonal = Color("album_tonal")
    static let onTonal = Color("album_on_tonal")
    static let outline = Color("album_outline")
    static let error = Color("album_error")
}

struct AlbumForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Form { content.listRowBackground(AlbumPaper.panel) }
    }
}

struct AlbumList<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        List { content.listRowBackground(AlbumPaper.panel) }
    }
}

extension View {
    @ViewBuilder
    func albumGlassButton(tint: Color = AlbumPaper.accent) -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glass).tint(tint)
        } else {
            buttonStyle(.bordered).tint(tint)
        }
    }

    func albumPageBackground() -> some View {
        scrollContentBackground(.hidden)
            .background(AlbumPaper.background.ignoresSafeArea())
            .tint(AlbumPaper.accent)
            .toolbarBackground(AlbumPaper.background, for: .navigationBar, .bottomBar)
    }

    func albumMessageAlert(_ message: Binding<String?>, title: String = L10n.text("拾贰")) -> some View {
        alert(title, isPresented: Binding(get: { message.wrappedValue != nil }, set: { presented in
            if !presented { message.wrappedValue = nil }
        })) {
            Button(L10n.text("好"), role: .cancel) { message.wrappedValue = nil }
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}

/// The unfilled album and the first-launch prints share the same landscape illustration.
struct AlbumLandscape: View {
    var dusk = false
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let sky = dusk ? Color(red: 0.86, green: 0.67, blue: 0.47) : Color(red: 0.95, green: 0.85, blue: 0.76)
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
                  dusk ? .init(red: 0.66, green: 0.46, blue: 0.35) : .init(red: 0.81, green: 0.66, blue: 0.52))
            ridge([(0,0.72),(0.17,0.62),(0.36,0.74),(0.62,0.57),(0.72,0.61),(1,0.43)],
                  dusk ? .init(red: 0.49, green: 0.33, blue: 0.26) : .init(red: 0.67, green: 0.51, blue: 0.39))
            ridge([(0,0.59),(0.23,0.68),(0.43,0.84),(0.66,0.79),(0.82,0.85),(1,0.69)],
                  dusk ? .init(red: 0.34, green: 0.24, blue: 0.21) : .init(red: 0.49, green: 0.35, blue: 0.26))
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
            .background(AlbumPaper.panel)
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
                    .lineLimit(2).foregroundStyle(AlbumPaper.ink)
                Label(album.id.shared ? L10n.text("好友分享") : L10n.text("我拥有的"),
                      systemImage: album.id.shared ? "person.2" : "person")
                    .font(.footnote).foregroundStyle(AlbumPaper.muted)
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
