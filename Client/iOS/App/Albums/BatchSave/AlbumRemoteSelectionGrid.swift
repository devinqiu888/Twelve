import SwiftUI
import UIKit

// PhotosPicker can only vend assets from Photos. Use UIKit selection with server item IDs.
struct AlbumRemoteSelectionGrid: UIViewRepresentable {
    let items: [AlbumItem]
    let album: Album.ID
    let service: AlbumService
    let encryptedAlbum: Bool
    let selecting: Bool
    let canDownload: Bool
    let selection: Set<String>
    let locked: Bool
    var canSelect: (AlbumItem) -> Bool = { _ in true }
    let open: (AlbumItem) -> Void
    var contextMenu: ((AlbumItem) -> UIMenu?)? = nil
    let failed: (Error) -> Void
    let toggle: (String) -> Void
    let refresh: () async -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let width = environment.container.effectiveContentSize.width
            let count = max(2, Int(width / 100))
            let side = max(1, (width - CGFloat(count - 1) * 2) / CGFloat(count))
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .absolute(side), heightDimension: .absolute(side)))
            let row = NSCollectionLayoutGroup.horizontal(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .absolute(side)),
                                                         repeatingSubitem: item, count: count)
            row.interItemSpacing = .fixed(2)
            let section = NSCollectionLayoutSection(group: row)
            section.interGroupSpacing = 2
            return section
        }
        let grid = UICollectionView(frame: .zero, collectionViewLayout: layout)
        grid.backgroundColor = UIColor(AlbumPaper.background)
        grid.alwaysBounceVertical = true
        grid.allowsMultipleSelection = false
        grid.allowsMultipleSelectionDuringEditing = true
        grid.dataSource = context.coordinator
        grid.delegate = context.coordinator
        grid.register(ThumbnailCell.self, forCellWithReuseIdentifier: "photo")
        let refreshControl = UIRefreshControl()
        refreshControl.addTarget(context.coordinator, action: #selector(Coordinator.refresh(_:)), for: .valueChanged)
        grid.refreshControl = refreshControl
        return grid
    }

    func updateUIView(_ grid: UICollectionView, context: Context) {
        let c = context.coordinator
        let changed = c.indices == nil || c.parent.items != items || c.parent.encryptedAlbum != encryptedAlbum
        let modeChanged = grid.isEditing != selecting
        let accessChanged = c.parent.canDownload != canDownload
        c.parent = self
        if modeChanged { grid.isEditing = selecting }
        if changed {
            c.indices = Dictionary(uniqueKeysWithValues: items.enumerated().map { ($0.element.id, $0.offset) })
            grid.reloadData()
        }
        if !changed && (modeChanged || accessChanged) {
            for path in grid.indexPathsForVisibleItems where items.indices.contains(path.item) {
                (grid.cellForItem(at: path) as? ThumbnailCell)?.configurePlayback(items[path.item], grid: self)
            }
        }
        if changed || modeChanged || c.applied != selection {
            let actual = Set((grid.indexPathsForSelectedItems ?? []).filter { items.indices.contains($0.item) }.map { items[$0.item].id })
            for id in actual.subtracting(selection) {
                if let i = c.indices?[id] { grid.deselectItem(at: IndexPath(item: i, section: 0), animated: false) }
            }
            for id in selection.subtracting(actual) {
                if let i = c.indices?[id] { grid.selectItem(at: IndexPath(item: i, section: 0), animated: false, scrollPosition: []) }
            }
            c.applied = selection
        }
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
        var parent: AlbumRemoteSelectionGrid
        var indices: [String: Int]?
        var applied: Set<String> = []
        init(_ parent: AlbumRemoteSelectionGrid) { self.parent = parent }

        func collectionView(_ grid: UICollectionView, numberOfItemsInSection section: Int) -> Int { parent.items.count }

        func collectionView(_ grid: UICollectionView, cellForItemAt path: IndexPath) -> UICollectionViewCell {
            let cell = grid.dequeueReusableCell(withReuseIdentifier: "photo", for: path) as! ThumbnailCell
            cell.show(parent.items[path.item], album: parent.album, service: parent.service, encryptedAlbum: parent.encryptedAlbum)
            cell.configurePlayback(parent.items[path.item], grid: parent)
            return cell
        }
        func collectionView(_ grid: UICollectionView, shouldSelectItemAt path: IndexPath) -> Bool {
            guard !parent.locked, parent.items.indices.contains(path.item) else { return false }
            return !parent.selecting || parent.canSelect(parent.items[path.item])
        }
        func collectionView(_ grid: UICollectionView, shouldDeselectItemAt path: IndexPath) -> Bool { !parent.locked }
        func collectionView(_ grid: UICollectionView, shouldBeginMultipleSelectionInteractionAt path: IndexPath) -> Bool {
            parent.selecting && collectionView(grid, shouldSelectItemAt: path)
        }
        func collectionView(_ grid: UICollectionView, didSelectItemAt path: IndexPath) {
            if parent.selecting { change(path, to: true) }
            else if parent.items.indices.contains(path.item) {
                grid.deselectItem(at: path, animated: false)
                parent.open(parent.items[path.item])
            }
        }
        func collectionView(_ grid: UICollectionView, didDeselectItemAt path: IndexPath) { change(path, to: false) }

        func collectionView(_ grid: UICollectionView, contextMenuConfigurationForItemsAt paths: [IndexPath],
                            point: CGPoint) -> UIContextMenuConfiguration? {
            guard let path = paths.first, paths.count == 1, !parent.selecting, !parent.locked,
                  parent.contextMenu != nil, parent.items.indices.contains(path.item) else { return nil }
            let item = parent.items[path.item]
            guard parent.contextMenu?(item) != nil else { return nil }
            let config = UIContextMenuConfiguration(identifier: item.id as NSString, previewProvider: nil) { [weak self] _ in
                guard let self, !parent.selecting, !parent.locked, let index = indices?[item.id],
                      parent.items.indices.contains(index) else { return nil }
                return parent.contextMenu?(parent.items[index])
            }
            config.preferredMenuElementOrder = .fixed
            return config
        }

        func collectionView(_ grid: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                            highlightPreviewForItemAt path: IndexPath) -> UITargetedPreview? {
            menuAnchor(in: grid, at: path)
        }

        func collectionView(_ grid: UICollectionView, contextMenuConfiguration configuration: UIContextMenuConfiguration,
                            dismissalPreviewForItemAt path: IndexPath) -> UITargetedPreview? {
            menuAnchor(in: grid, at: path)
        }

        private func menuAnchor(in grid: UICollectionView, at path: IndexPath) -> UITargetedPreview? {
            guard let cell = grid.cellForItem(at: path) else { return nil }
            // A nil preview provider still lifts the cell snapshot. Anchor the system menu to a clear point.
            let anchor = UIView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
            let parameters = UIPreviewParameters()
            parameters.backgroundColor = .clear
            let target = UIPreviewTarget(container: grid, center: cell.center)
            return UITargetedPreview(view: anchor, parameters: parameters, target: target)
        }

        private func change(_ path: IndexPath, to selected: Bool) {
            guard parent.selecting, !parent.locked, parent.items.indices.contains(path.item) else { return }
            let id = parent.items[path.item].id
            guard applied.contains(id) != selected else { return }
            if selected {
                guard parent.canSelect(parent.items[path.item]) else { return }
                applied.insert(id)
            } else { applied.remove(id) }
            parent.toggle(id)
        }

        @objc func refresh(_ control: UIRefreshControl) {
            Task { @MainActor in await parent.refresh(); control.endRefreshing() }
        }
    }
}

private final class ThumbnailCell: UICollectionViewListCell {
    private let photo = UIImageView()
    private let badge = UIImageView()
    private let encryptionLabel = UILabel()
    private var liveSurface: LivePhotoPressView.Surface?
    private var load: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        photo.contentMode = .scaleAspectFill
        photo.clipsToBounds = true
        let background = UIView()
        photo.frame = background.bounds
        photo.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        background.addSubview(photo)
        badge.tintColor = .white
        badge.layer.shadowOpacity = 0.8
        badge.layer.shadowRadius = 2
        badge.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(badge)
        encryptionLabel.text = L10n.text("未加密")
        encryptionLabel.font = .preferredFont(forTextStyle: .caption2)
        encryptionLabel.textColor = .white
        encryptionLabel.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        encryptionLabel.translatesAutoresizingMaskIntoConstraints = false
        background.addSubview(encryptionLabel)
        NSLayoutConstraint.activate([encryptionLabel.topAnchor.constraint(equalTo: background.topAnchor, constant: 3),
                                     encryptionLabel.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 3)])
        NSLayoutConstraint.activate([badge.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -5),
                                     badge.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -5)])
        var config = UIBackgroundConfiguration.clear()
        config.backgroundColor = UIColor(AlbumPaper.panel)
        config.customView = background
        automaticallyUpdatesBackgroundConfiguration = false
        backgroundConfiguration = config
        accessories = [.multiselect()]
        isAccessibilityElement = true
    }
    required init?(coder: NSCoder) { nil }
    func configurePlayback(_ item: AlbumItem, grid: AlbumRemoteSelectionGrid) {
        guard item.kind == .livePhoto, grid.canDownload, !grid.selecting, grid.contextMenu == nil else {
            removePlayback()
            return
        }
        guard liveSurface == nil else { return }
        let view = LivePhotoPressView.Surface(collectionCell: true)
        view.isAccessibilityElement = false
        view.frame = contentView.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.player.contentMode = .scaleAspectFill
        let service = grid.service, album = grid.album
        view.originals = { try await service.originals(for: item, in: album) }
        view.onError = grid.failed
        view.configurePlayback(allowed: true)
        contentView.addSubview(view)
        liveSurface = view
        accessibilityHint = L10n.text("轻点打开，按住播放实况。")
    }
    private func removePlayback() {
        liveSurface?.clear()
        liveSurface?.removeFromSuperview()
        liveSurface = nil
        accessibilityHint = nil
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        removePlayback()
        load?.cancel()
        photo.image = nil
        badge.image = nil
    }
    func show(_ item: AlbumItem, album: Album.ID, service: AlbumService, encryptedAlbum: Bool) {
        load?.cancel()
        accessibilityLabel = item.kind.label + L10n.text("，") + item.filename
        encryptionLabel.isHidden = !encryptedAlbum || item.components?["original"]?.keyID != nil
        if !encryptionLabel.isHidden { accessibilityLabel = (accessibilityLabel ?? "") + L10n.text("，未加密") }
        badge.image = item.kind == .livePhoto ? UIImage(systemName: "livephoto") :
            (item.kind == .video ? UIImage(systemName: "video.fill") : nil)
        photo.image = item.thumbnail.flatMap(UIImage.init(data:))
        load = Task { [weak self] in
            let data = await service.thumbnail(item, album: album)
            guard !Task.isCancelled, let data else { return }
            self?.photo.image = UIImage(data: data)
        }
    }
}
