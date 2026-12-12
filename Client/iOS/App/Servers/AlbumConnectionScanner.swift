import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import Vision
import VisionKit

extension View {
    func albumScanner(isPresented: Binding<Bool>, connections: AlbumConnections) -> some View {
        modifier(AlbumScannerSheet(isPresented: isPresented, connections: connections))
    }
}

private struct AlbumScannerSheet: ViewModifier {
    @Binding var isPresented: Bool
    let connections: AlbumConnections
    @State private var result: URL?

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented, onDismiss: {
            guard let url = result else { return }
            result = nil
            connections.handleScan(url)
        }) {
            AlbumConnectionScanner { url in
                result = url
                isPresented = false
            }
        }
    }
}

struct AlbumConnectionScanner: View {
    var acceptsDevice: ((URL) -> Bool)? = nil
    let onScan: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cameraReady = false
    @State private var message: String?
    @State private var cameraHint: String?
    @State private var photo: PhotosPickerItem?
    @State private var finished = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if cameraReady {
                    AlbumCameraReader(found: read, failed: {
                        cameraReady = false
                        message = L10n.text("相机暂时不可用，请从照片选择二维码。")
                    })
                    .clipShape(RoundedRectangle(cornerRadius: 16))
                } else {
                    Spacer()
                    Image(systemName: "qrcode.viewfinder").font(.system(size: 56)).accessibilityHidden(true)
                    Spacer()
                }
                Text(cameraHint ?? (acceptsDevice == nil ? L10n.text("扫描服务连接码或相册邀请二维码。") : L10n.text("扫描新成员手机上本相册的设备授权码。")))
                    .font(.callout).foregroundStyle(AlbumPaper.muted).multilineTextAlignment(.center)
                PhotosPicker(selection: $photo, matching: .images) {
                    Label(L10n.text("从照片选择二维码"), systemImage: "photo")
                        .frame(minHeight: 44)
                }
            }
            .padding()
            .albumPageBackground()
            .albumMessageAlert($message, title: L10n.text("无法扫码"))
            .navigationTitle(acceptsDevice == nil ? L10n.text("扫一扫") : L10n.text("扫描设备码")).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L10n.text("取消")) { dismiss() } } }
        }
        .task {
            guard DataScannerViewController.isSupported else {
                cameraHint = L10n.text("此设备可以从照片选择二维码。")
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            cameraReady = allowed && DataScannerViewController.isAvailable
            if !cameraReady { cameraHint = L10n.text("可以从照片选择二维码，也可以在系统设置中允许相机访问。") }
        }
        .task(id: photo) {
            guard let photo else { return }
            do {
                guard let data = try await photo.loadTransferable(type: Data.self) else { throw AlbumServer.Problem.address }
                let values = try await Task.detached(priority: .userInitiated) {
                    let request = VNDetectBarcodesRequest()
                    request.symbologies = [.qr]
                    let handler = VNImageRequestHandler(data: data)
                    if (try? handler.perform([request])) != nil {
                        let values = request.results?.compactMap(\.payloadStringValue) ?? []
                        if !values.isEmpty { return values }
                    }
                    guard let image = CIImage(data: data, options: [.applyOrientationProperty: true]) else {
                        throw AlbumServer.Problem.address
                    }
                    let context = CIContext(options: [.useSoftwareRenderer: true])
                    let detector = CIDetector(ofType: CIDetectorTypeQRCode, context: context,
                                              options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
                    return detector?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } ?? []
                }.value
                try Task.checkCancellation()
                if !values.contains(where: read) { message = L10n.text("照片里没有可用的服务或相册二维码，请选择另一张。") }
            } catch {
                if !Task.isCancelled { message = L10n.text("无法读取这张照片，请重新选择。") }
            }
        }
    }

    @discardableResult
    private func read(_ raw: String) -> Bool {
        guard !finished else { return true }
        guard let link = URL(string: raw), acceptsDevice?(link) ?? (AlbumScanTarget(link) != nil) else {
            message = L10n.text("二维码类型或相册不匹配。")
            return false
        }
        finished = true
        onScan(link)
        return true
    }
}

private struct AlbumCameraReader: UIViewControllerRepresentable {
    let found: (String) -> Bool
    let failed: () -> Void

    func makeUIViewController(context: Context) -> Camera {
        Camera(found: found, failed: failed)
    }
    func updateUIViewController(_ controller: Camera, context: Context) {}

    final class Camera: UIViewController, DataScannerViewControllerDelegate {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                isHighFrameRateTrackingEnabled: false)
        let found: (String) -> Bool
        let failed: () -> Void
        init(found: @escaping (String) -> Bool, failed: @escaping () -> Void) {
            self.found = found
            self.failed = failed
            super.init(nibName: nil, bundle: nil)
        }
        required init?(coder: NSCoder) { nil }
        override func viewDidLoad() {
            super.viewDidLoad()
            scanner.delegate = self
            addChild(scanner)
            scanner.view.frame = view.bounds
            scanner.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(scanner.view)
            scanner.didMove(toParent: self)
        }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            do { try scanner.startScanning() } catch { failed() }
        }
        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            scanner.stopScanning()
        }
        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                if case .barcode(let code) = item, let value = code.payloadStringValue, found(value) {
                    dataScanner.stopScanning()
                    break
                }
            }
        }
        func dataScanner(_ dataScanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) { failed() }
    }
}
