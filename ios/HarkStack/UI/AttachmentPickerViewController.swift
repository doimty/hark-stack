import UIKit
import Photos

final class AttachmentPickerViewController: UICollectionViewController, UICollectionViewDelegateFlowLayout {
    enum Choice { case photo(UIImage), library, files }

    private static let gap = Theme.Layout.Attachment.gap
    private var onPick: ((Choice) -> Void)?
    private var photos: PHFetchResult<PHAsset>?
    private var selectionRequest: PHImageRequestID?

    static func sheet(onPick: @escaping (Choice) -> Void) -> UIViewController {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = gap
        layout.minimumInteritemSpacing = gap
        let picker = AttachmentPickerViewController(collectionViewLayout: layout)
        picker.onPick = onPick
        let navigation = UINavigationController(rootViewController: picker)
        navigation.modalPresentationStyle = .pageSheet
        navigation.isToolbarHidden = false
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = Theme.Layout.sheetRadius
        }
        return navigation
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "最近照片"
        collectionView.accessibilityIdentifier = "attachments.grid"
        collectionView.backgroundColor = Theme.sheetBg
        collectionView.register(PhotoCell.self, forCellWithReuseIdentifier: "photo")
        navigationItem.leftBarButtonItem = UIBarButtonItem(primaryAction: UIAction(title: "取消") { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "attachments.cancel"
        toolbarItems = [
            .flexibleSpace(), action("照片", symbol: "photo.on.rectangle", choice: .library),
            .flexibleSpace(), action("文件", symbol: "folder", choice: .files), .flexibleSpace(),
        ]
        loadRecents()
    }

    private func action(_ title: String, symbol: String, choice: Choice) -> UIBarButtonItem {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: Theme.Icon.attachment))
        config.imagePadding = Theme.Space.small
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var result = attributes
            result.font = Theme.Font.emphasis
            return result
        }
        config.baseForegroundColor = Theme.accent
        let button = UIButton(configuration: config)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.touchTarget).isActive = true
        button.accessibilityIdentifier = title == "照片" ? "attachments.library" : "attachments.files"
        button.addAction(UIAction { [weak self] _ in self?.finish(choice) }, for: .touchUpInside)
        return UIBarButtonItem(customView: button)
    }

    private func loadRecents() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined {
            let authorize = UIAction(title: "允许访问") { [weak self] _ in
                Task {
                    _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                    self?.loadRecents()
                }
            }
            navigationItem.rightBarButtonItem = UIBarButtonItem(primaryAction: authorize)
            navigationItem.rightBarButtonItem?.accessibilityIdentifier = "attachments.authorize"
            return
        }
        navigationItem.rightBarButtonItem = nil
        guard status == .authorized || status == .limited else { return }
        Task { [weak self] in
            let recent = await Task.detached(priority: .userInitiated) {
                let options = PHFetchOptions()
                options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                options.fetchLimit = 36
                return PHAsset.fetchAssets(with: .image, options: options)
            }.value
            guard recent.count > 0 else { return }
            self?.photos = recent
            self?.collectionView.reloadData()
        }
    }

    override func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        photos?.count ?? 15
    }

    func collectionView(_ collectionView: UICollectionView, layout collectionViewLayout: UICollectionViewLayout,
                        sizeForItemAt indexPath: IndexPath) -> CGSize {
        let side = floor((collectionView.bounds.width - (Theme.Layout.Attachment.columns - 1) * Self.gap) / Theme.Layout.Attachment.columns)
        return CGSize(width: side, height: side)
    }

    override func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: indexPath) as! PhotoCell
        cell.configure(photos?.object(at: indexPath.item))
        cell.accessibilityIdentifier = "attachment.photo.\(indexPath.item)"
        return cell
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: false)
        guard selectionRequest == nil else { return }
        guard let cell = collectionView.cellForItem(at: indexPath) as? PhotoCell, let asset = cell.displayedAsset else {
            finish(.library)
            return
        }
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.accessibilityLabel = "正在读取照片"
        spinner.startAnimating()
        navigationItem.titleView = spinner
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        selectionRequest = PHImageManager.default().requestImage(
            for: asset, targetSize: PHImageManagerMaximumSize, contentMode: .aspectFit, options: options
        ) { [weak self, weak spinner] image, info in
            guard info?[PHImageResultIsDegradedKey] as? Bool != true else { return }
            DispatchQueue.main.async {
                guard let self, let spinner, self.navigationItem.titleView === spinner else { return }
                self.selectionRequest = nil
                self.navigationItem.titleView = nil
                guard let image else {
                    Toast.show("无法读取附件", isError: true, in: self.navigationController?.view ?? self.view)
                    return
                }
                self.finish(.photo(image))
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let selectionRequest {
            PHImageManager.default().cancelImageRequest(selectionRequest)
            self.selectionRequest = nil
            navigationItem.titleView = nil
        }
    }

    private func finish(_ choice: Choice) {
        guard let onPick else { return }
        self.onPick = nil
        dismiss(animated: true) { onPick(choice) }
    }
}

private final class PhotoCell: UICollectionViewCell {
    private let thumbnail = UIImageView()
    private var assetID: String?
    private var request: PHImageRequestID?
    private(set) var displayedAsset: PHAsset?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        contentView.backgroundColor = Theme.accent.withAlphaComponent(0.08)
        thumbnail.frame = contentView.bounds
        thumbnail.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        thumbnail.clipsToBounds = true
        thumbnail.tintColor = Theme.text3
        contentView.addSubview(thumbnail)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
        assetID = nil
        displayedAsset = nil
    }

    func configure(_ asset: PHAsset?) {
        thumbnail.contentMode = .center
        thumbnail.image = UIImage(systemName: "photo", withConfiguration: UIImage.SymbolConfiguration(pointSize: Theme.Icon.placeholder))
        accessibilityLabel = "从相册选择照片"
        guard let asset else { return }
        assetID = asset.localIdentifier
        let side = bounds.width * UIScreen.main.scale
        request = PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: nil
        ) { [weak self] image, _ in
            guard let image else { return }
            DispatchQueue.main.async {
                guard let self, self.assetID == asset.localIdentifier else { return }
                self.displayedAsset = asset
                self.accessibilityLabel = asset.creationDate.map {
                    "照片，\($0.formatted(date: .abbreviated, time: .shortened))"
                } ?? "照片"
                self.thumbnail.contentMode = .scaleAspectFill
                self.thumbnail.image = image
            }
        }
    }
}
