import CoreImage.CIFilterBuiltins
import SwiftUI

struct AlbumConnectionCodeView: View {
    let server: AlbumServer
    let name: String
    private var url: URL { server.api.appendingPathComponent("connect") }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Text(name).font(.title2.weight(.semibold))
                AlbumQRCode(url: url)
                Text(url.absoluteString).font(.callout).textSelection(.enabled)
                ShareLink(L10n.text("分享连接码链接"), item: url).albumGlassButton()
            }.padding(24).frame(maxWidth: .infinity)
        }
        .albumPageBackground()
        .navigationTitle(L10n.text("服务连接码")).navigationBarTitleDisplayMode(.inline)
    }
}

struct AlbumQRCode: View {
    let url: URL
    private static let context = CIContext()
    private var qr: UIImage? {
        let generator = CIFilter.qrCodeGenerator()
        generator.message = Data(url.absoluteString.utf8)
        guard let image = generator.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let bitmap = Self.context.createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: bitmap)
    }

    var body: some View {
        if let qr {
            Image(uiImage: qr).interpolation(.none).resizable().scaledToFit()
                .padding(24).frame(maxWidth: 280).background(.white).accessibilityLabel(L10n.text("二维码"))
        } else { Text(L10n.text("无法显示二维码，请使用下方链接。")) }
    }
}
