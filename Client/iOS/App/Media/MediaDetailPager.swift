import AVKit
import SwiftUI

struct MediaDetailPager<Page: View>: View {
    let items: [AlbumItem]
    let startingAt: AlbumItem
    @ViewBuilder let page: (AlbumItem, MediaDetailPresentation) -> Page

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var lifecycle: AlbumSceneLifecycle

    var body: some View {
        MediaPageController(items: items, startingID: startingAt.id,
                            sceneIsActive: lifecycle.phase == .active,
                            close: { dismiss() }, page: page)
            .background { AlbumPaper.background.ignoresSafeArea() }
            .overlay(alignment: .topTrailing) {
                Button { dismiss() } label: {
                    Text(L10n.text("完成"))
                        .font(.body.weight(.semibold))
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .mediaControlBackground(in: Capsule())
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.top, 4)
            }
            .tint(AlbumPaper.ink)
            .preferredColorScheme(.dark)
            .statusBarHidden()
    }
}

extension View {
    func mediaControlBackground<S: Shape>(in shape: S) -> some View {
        foregroundStyle(.white)
            .background(.black.opacity(0.65), in: shape)
            .contentShape(shape)
    }
}

struct MediaMoreButtonLabel: View {
    var body: some View {
        Label(L10n.text("更多操作"), systemImage: "ellipsis")
            .labelStyle(.iconOnly)
            .font(.system(size: 18, weight: .bold))
            .frame(width: 44, height: 44)
            .mediaControlBackground(in: Circle())
    }
}

final class MediaDetailPresentation: ObservableObject {
    @Published fileprivate(set) var isCurrent = false {
        didSet { if !isCurrent { stopMedia() } }
    }
    @Published fileprivate(set) var sceneIsActive = false {
        didSet { if !sceneIsActive { stopMedia() } }
    }
    var canPlay: Bool { isCurrent && sceneIsActive }
    var originalRead: Task<MediaFiles, Error>?
    @Published var player: AVPlayer?
    private(set) var playbackGeneration = UUID()

    private func stopMedia() {
        playbackGeneration = UUID()
        player?.pause()
        player = nil
        originalRead?.cancel()
        originalRead = nil
    }
    fileprivate var zoomChanged: ((Bool) -> Void)?

    func setZoomed(_ zoomed: Bool) { zoomChanged?(zoomed) }
}

private struct MediaPageController<Page: View>: UIViewControllerRepresentable {
    let items: [AlbumItem]
    let startingID: AlbumItem.ID
    let sceneIsActive: Bool
    let close: () -> Void
    let page: (AlbumItem, MediaDetailPresentation) -> Page

    func makeCoordinator() -> Coordinator { Coordinator(fallbackID: startingID) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let controller = UIPageViewController(transitionStyle: .scroll, navigationOrientation: .horizontal)
        controller.view.backgroundColor = UIColor(AlbumPaper.background)
        controller.overrideUserInterfaceStyle = .dark
        controller.dataSource = context.coordinator
        controller.delegate = context.coordinator
        context.coordinator.connect(to: controller)
        return controller
    }

    func updateUIViewController(_ controller: UIPageViewController, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleUIViewController(_ controller: UIPageViewController, coordinator: Coordinator) {
        coordinator.current?.presentation.isCurrent = false
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        private let fallbackID: AlbumItem.ID
        private var configuration: MediaPageController?
        private weak var controller: UIPageViewController?
        private weak var scrollView: UIScrollView?
        private let hosts = NSHashTable<Host>.weakObjects()
        private var orderedIDs: [AlbumItem.ID] = []
        private var transitioning = false
        private var closing = false
        private(set) var current: Host?

        init(fallbackID: AlbumItem.ID) { self.fallbackID = fallbackID }

        func connect(to controller: UIPageViewController) {
            self.controller = controller
            scrollView = controller.view.subviews.compactMap { $0 as? UIScrollView }.first
            scrollView?.panGestureRecognizer.maximumNumberOfTouches = 1
        }

        func update(_ configuration: MediaPageController) {
            self.configuration = configuration
            reconcile()
        }

        private func reconcile() {
            guard let configuration, !closing else { return }
            let id = current?.itemID ?? fallbackID
            guard configuration.items.contains(where: { $0.id == id }) else {
                closing = true
                current?.presentation.isCurrent = false
                DispatchQueue.main.async { configuration.close() }
                return
            }
            let itemsByID = Dictionary(configuration.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for host in hosts.allObjects {
                if host.presentation.sceneIsActive != configuration.sceneIsActive {
                    host.presentation.sceneIsActive = configuration.sceneIsActive
                }
                if let item = itemsByID[host.itemID] {
                    host.rootView = configuration.page(item, host.presentation)
                }
            }
            guard !transitioning else { return }
            let ids = configuration.items.map(\.id)
            if current == nil, let initial = makeHost(id) {
                commit(initial)
                controller?.setViewControllers([initial], direction: .forward, animated: false)
            } else if ids != orderedIDs, let current {
                // Flush UIKit's cached neighbors when the grid order changes.
                controller?.setViewControllers([current], direction: .forward, animated: false)
            }
            orderedIDs = ids
        }

        private func makeHost(_ id: AlbumItem.ID) -> Host? {
            guard let configuration, let item = configuration.items.first(where: { $0.id == id }) else { return nil }
            let presentation = MediaDetailPresentation()
            presentation.sceneIsActive = configuration.sceneIsActive
            let host = Host(itemID: id, presentation: presentation, rootView: configuration.page(item, presentation))
            presentation.zoomChanged = { [weak self, weak host] zoomed in
                guard let self, let host, current === host else { return }
                scrollView?.isScrollEnabled = !zoomed
            }
            hosts.add(host)
            return host
        }

        private func commit(_ host: Host) {
            guard current !== host else { return }
            current?.presentation.isCurrent = false
            current = host
            scrollView?.isScrollEnabled = true
            host.presentation.isCurrent = true
        }

        private func neighbor(of viewController: UIViewController, offset: Int) -> UIViewController? {
            guard let host = viewController as? Host, let items = configuration?.items,
                  let index = items.firstIndex(where: { $0.id == host.itemID }),
                  items.indices.contains(index + offset) else { return nil }
            return makeHost(items[index + offset].id)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerBefore viewController: UIViewController) -> UIViewController? {
            neighbor(of: viewController, offset: -1)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerAfter viewController: UIViewController) -> UIViewController? {
            neighbor(of: viewController, offset: 1)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                willTransitionTo pendingViewControllers: [UIViewController]) {
            transitioning = true
        }

        func pageViewController(_ pageViewController: UIPageViewController, didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController], transitionCompleted completed: Bool) {
            transitioning = false
            guard !closing else { return }
            if completed, let host = pageViewController.viewControllers?.first as? Host {
                commit(host)
            }
            reconcile()
        }
    }

    final class Host: UIHostingController<Page> {
        let itemID: AlbumItem.ID
        let presentation: MediaDetailPresentation

        init(itemID: AlbumItem.ID, presentation: MediaDetailPresentation, rootView: Page) {
            self.itemID = itemID
            self.presentation = presentation
            super.init(rootView: rootView)
            view.backgroundColor = UIColor(AlbumPaper.background)
        }

        @MainActor required dynamic init?(coder: NSCoder) { nil }
    }
}

struct MediaDetailImage: UIViewRepresentable {
    let image: UIImage
    let accessibilityLabel: String
    let presentation: MediaDetailPresentation

    func makeUIView(context: Context) -> ZoomView { ZoomView() }

    func updateUIView(_ view: ZoomView, context: Context) {
        view.zoomChanged = presentation.setZoomed
        view.setImage(image, accessibilityLabel: accessibilityLabel)
        if !presentation.isCurrent { view.setZoomScale(1, animated: false) }
    }

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        private let imageView = UIImageView()
        private var fittedViewport: CGSize = .zero
        var zoomChanged: ((Bool) -> Void)?

        init() {
            super.init(frame: .zero)
            delegate = self
            minimumZoomScale = 1
            maximumZoomScale = 4
            bouncesZoom = false
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            panGestureRecognizer.isEnabled = false
            imageView.contentMode = .scaleAspectFit
            imageView.isAccessibilityElement = true
            imageView.accessibilityTraits = .image
            addSubview(imageView)
        }

        required init?(coder: NSCoder) { nil }

        func setImage(_ image: UIImage, accessibilityLabel: String) {
            imageView.accessibilityLabel = accessibilityLabel
            guard imageView.image !== image else { return }
            imageView.image = image
            fittedViewport = .zero
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if fittedViewport != bounds.size, let size = imageView.image?.size,
               bounds.width > 0, bounds.height > 0 {
                fittedViewport = bounds.size
                setZoomScale(1, animated: false)
                let fit = min(bounds.width / size.width, bounds.height / size.height)
                imageView.frame = CGRect(origin: .zero, size: CGSize(width: size.width * fit, height: size.height * fit))
                contentSize = imageView.bounds.size
            }
            let x = max(0, (bounds.width - contentSize.width) / 2)
            let y = max(0, (bounds.height - contentSize.height) / 2)
            let inset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
            if contentInset != inset { contentInset = inset }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let zoomed = zoomScale > minimumZoomScale
            panGestureRecognizer.isEnabled = zoomed
            zoomChanged?(zoomed)
            setNeedsLayout()
        }
    }
}
