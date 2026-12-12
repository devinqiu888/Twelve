import PhotosUI
import SwiftUI

/// Keep the touch target in place while the two original resources arrive.
struct LivePhotoPressView: UIViewRepresentable {
    let label: String
    var fillsTile = false
    let autoplaysOnOpen: Bool
    let showsInlineSpinner: Bool
    let playbackAllowed: Bool
    var open: (() -> Void)?
    let originals: () async throws -> MediaFiles
    let onError: (Error) -> Void

    init(label: String, fillsTile: Bool = false, autoplaysOnOpen: Bool = false,
         showsInlineSpinner: Bool = true, playbackAllowed: Bool = true, open: (() -> Void)? = nil,
         originals: @escaping () async throws -> MediaFiles, onError: @escaping (Error) -> Void) {
        self.label = label
        self.fillsTile = fillsTile
        self.autoplaysOnOpen = autoplaysOnOpen
        self.showsInlineSpinner = showsInlineSpinner
        self.playbackAllowed = playbackAllowed
        self.open = open
        self.originals = originals
        self.onError = onError
    }

    func makeUIView(context: Context) -> Surface { Surface() }

    func updateUIView(_ view: Surface, context: Context) {
        view.showsInlineSpinner = showsInlineSpinner
        view.accessibilityLabel = label
        view.accessibilityHint = open == nil ? "按住播放实况，松开停止。轻点两下也可以播放。" : "轻点打开，按住播放实况。"
        view.open = open
        view.originals = originals
        view.onError = onError
        view.player.contentMode = fillsTile ? .scaleAspectFill : .scaleAspectFit
        view.configurePlayback(autoplaysOnOpen: autoplaysOnOpen, allowed: playbackAllowed)
    }

    static func dismantleUIView(_ view: Surface, coordinator: ()) { view.clear() }

    final class Surface: UIView, PHLivePhotoViewDelegate {
        let player = PHLivePhotoView()
        private let spinner = UIActivityIndicatorView(style: .medium)
        var showsInlineSpinner = true
        var originals: (() async throws -> MediaFiles)?
        var onError: ((Error) -> Void)?
        var open: (() -> Void)?
        private var load: Task<Void, Never>?
        private var files: MediaFiles?
        private var wantsPlayback = false
        private var autoplaysOnOpen = false
        private var didAutoplay = false
        private var playbackAllowed = false

        private let collectionCell: Bool

        init(collectionCell: Bool = false) {
            self.collectionCell = collectionCell
            super.init(frame: .zero)
            clipsToBounds = true
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityValue = "静止"
            player.frame = bounds
            player.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            player.isUserInteractionEnabled = false
            player.isHidden = true
            player.delegate = self
            addSubview(player)
            spinner.backgroundColor = UIColor.black.withAlphaComponent(0.55)
            spinner.color = .white
            spinner.layer.cornerRadius = 14
            spinner.hidesWhenStopped = true
            addSubview(spinner)
            let hold = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
            hold.minimumPressDuration = 0.32
            addGestureRecognizer(hold)
            if !collectionCell {
                let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
                tap.require(toFail: hold)
                addGestureRecognizer(tap)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            spinner.frame = CGRect(x: bounds.midX - 18, y: bounds.midY - 18, width: 36, height: 36)
        }

        @objc private func tapped() { open?() }

        @objc private func pressed(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began: beginPress()
            case .ended, .cancelled, .failed: endPress()
            default: break
            }
        }

        override func accessibilityActivate() -> Bool {
            if let open { open() }
            else if wantsPlayback { endPress() }
            else { beginPress() }
            return true
        }

        func configurePlayback(autoplaysOnOpen: Bool, allowed: Bool) {
            self.autoplaysOnOpen = autoplaysOnOpen
            playbackAllowed = allowed
            if allowed { autoplayIfReady() }
            else if wantsPlayback { endPress() }
        }

        private var canPlay: Bool {
            playbackAllowed && window?.windowScene?.activationState == .foregroundActive
        }

        private func autoplayIfReady() {
            guard autoplaysOnOpen, !didAutoplay, canPlay else { return }
            didAutoplay = true
            beginPress()
        }

        private func beginPress() {
            guard canPlay, !wantsPlayback else { return }
            wantsPlayback = true
            if player.livePhoto != nil {
                player.startPlayback(with: .full)
                return
            }
            accessibilityValue = "正在载入实况"
            if showsInlineSpinner { spinner.startAnimating() }
            guard load == nil, let originals else { return }
            load = Task { [weak self] in
                do {
                    let files = try await originals()
                    try Task.checkCancellation()
                    let photo = try await NativeLivePhoto.load(photo: files.original, movie: files.paired)
                    try Task.checkCancellation()
                    guard let self else { return }
                    self.files = files
                    self.player.livePhoto = photo
                    self.player.isHidden = false
                    self.accessibilityValue = "静止"
                    self.spinner.stopAnimating()
                    self.load = nil
                    if self.wantsPlayback { self.player.startPlayback(with: .full) }
                } catch {
                    guard !Task.isCancelled, let self else { return }
                    self.load = nil
                    self.endPress()
                    self.accessibilityValue = "静止"
                    self.onError?(error)
                }
            }
        }

        func endPress() {
            if collectionCell || open != nil {
                // A released grid thumbnail should not stay queued for its original.
                load?.cancel()
                load = nil
            }
            wantsPlayback = false
            accessibilityValue = "静止"
            spinner.stopAnimating()
            player.stopPlayback()
        }

        func livePhotoView(_ livePhotoView: PHLivePhotoView, willBeginPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            accessibilityValue = "正在播放"
        }

        func livePhotoView(_ livePhotoView: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            accessibilityValue = "静止"
            wantsPlayback = false
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: UIScene.didActivateNotification, object: nil)
            center.removeObserver(self, name: UIScene.willDeactivateNotification, object: nil)
            guard let scene = window?.windowScene else { clear(); return }
            center.addObserver(self, selector: #selector(sceneChanged(_:)), name: UIScene.didActivateNotification, object: scene)
            center.addObserver(self, selector: #selector(sceneChanged(_:)), name: UIScene.willDeactivateNotification, object: scene)
            autoplayIfReady()
        }

        @objc private func sceneChanged(_ notification: Notification) {
            if notification.name == UIScene.didActivateNotification { autoplayIfReady() }
            else { endPress() }
        }

        func clear() {
            endPress()
            load?.cancel()
            load = nil
            player.livePhoto = nil
            player.isHidden = true
            files = nil
        }
    }
}
