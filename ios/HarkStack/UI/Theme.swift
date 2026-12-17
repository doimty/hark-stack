import UIKit

/// TG reference: TelegramMessenger/Telegram-iOS, PresentationTheme and ChatPresentationData.
/// Hark's light/dark pairs build on docs/ui-spec.md §3, with stronger contrast for small text.
enum Theme {
    /// Shared UIKit scale. Component sizes below are named adaptations of the
    /// Telegram 871072ba reference; source links and differences live in docs/uikit-scale.md.
    enum Space {
        static let hairline: CGFloat = 1
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let small: CGFloat = 6
        static let medium: CGFloat = 8
        static let regular: CGFloat = 12
        static let page: CGFloat = 16
        static let large: CGFloat = 20
        static let section: CGFloat = 24
        static let extra: CGFloat = 32
    }

    enum TypeSize {
        static let timestamp: CGFloat = 11
        static let caption: CGFloat = 13
        static let detail: CGFloat = 14
        static let body: CGFloat = 15
        static let message: CGFloat = 16
        static let title: CGFloat = 17
        static let sheet: CGFloat = 20
        static let profile: CGFloat = 22
        static let heading: CGFloat = 28
        static let profileInitial: CGFloat = 38
    }

    enum Font {
        static let heading = UIFont.systemFont(ofSize: TypeSize.heading, weight: .bold)
        static let sheetTitle = UIFont.systemFont(ofSize: TypeSize.sheet, weight: .semibold)
        static let profile = UIFont.systemFont(ofSize: TypeSize.profile, weight: .bold)
        static let title = UIFont.systemFont(ofSize: TypeSize.title, weight: .semibold)
        static let body = UIFont.systemFont(ofSize: TypeSize.title)
        static let message = UIFont.systemFont(ofSize: TypeSize.message)
        static let preview = UIFont.systemFont(ofSize: TypeSize.body)
        static let emphasis = UIFont.systemFont(ofSize: TypeSize.body, weight: .medium)
        static let detail = UIFont.systemFont(ofSize: TypeSize.detail)
        static let caption = UIFont.systemFont(ofSize: TypeSize.caption)
        static let date = UIFont.systemFont(ofSize: TypeSize.caption, weight: .medium)
        static let badge = UIFont.monospacedDigitSystemFont(ofSize: TypeSize.detail, weight: .regular)
        static let timestamp = UIFont.monospacedDigitSystemFont(ofSize: TypeSize.timestamp, weight: .regular)
        static let code = UIFont.monospacedSystemFont(ofSize: TypeSize.detail, weight: .regular)
    }

    enum Icon {
        static let small = Space.regular
        static let navigation: CGFloat = 18
        static let attachment: CGFloat = 20
        static let tab: CGFloat = 20
        static let send: CGFloat = 15
        static let stop: CGFloat = 11
        static let banner: CGFloat = 16
        static let placeholder: CGFloat = 24
        static let row = navigation
        static let chevron = CGSize(width: 8, height: 13)
    }

    enum Radius {
        static let small: CGFloat = 6
        static let control: CGFloat = 12
        static let group: CGFloat = 14
        static let bubble: CGFloat = 16
        static let sheet: CGFloat = 22
    }

    enum Layout {
        @MainActor static let pixel = 1 / UIScreen.main.scale
        static let pageInset = Space.page
        static let groupRadius = Radius.group
        static let sheetRadius = Radius.sheet
        static let actionHeight: CGFloat = 52
        static let touchTarget: CGFloat = 44

        // TG ChatListItemNode: a single text column shared by both baselines and the separator.
        static let rowHeight: CGFloat = 72
        static let avatar: CGFloat = 54
        static let avatarInset = Space.regular
        static let textInset = avatarInset + avatar + Space.regular
        static let profileAvatar: CGFloat = 96
        static let badgeDiameter: CGFloat = 20
        static let listBaselineOffset = Space.regular
        static let sheetMaximumWidth: CGFloat = 480
        static let welcomeMaximumWidth: CGFloat = 420
        static let welcomeWaveHeight: CGFloat = 84
        static let exportHeight: CGFloat = 280
        static let providerIconBox: CGFloat = 30
        static let profileHeaderEstimate: CGFloat = 210
        static let settingsRowEstimate: CGFloat = 62
        static let secondaryTextGap = Space.xxs
        static let badgeInsets = UIEdgeInsets(top: 0, left: Space.small, bottom: 0, right: Space.small)
        static let mediaHeight: CGFloat = 200
        static let mediaWidth: CGFloat = 248
        static let fileIcon: CGFloat = 40

        // TG ChatMessageBubbleItemNode: merge only the sender side of adjacent bubbles.
        static let bubbleFraction: CGFloat = 0.68
        static let bubbleMaximumWidth: CGFloat = 340
        static let bubbleMinimumWidth: CGFloat = 40
        static let bubbleMinimumHeight: CGFloat = 35
        static let bubbleEdge = Space.regular
        static let bubbleRadius = Radius.bubble
        static let joinedRadius = Radius.small
        static let bubblePadding = UIEdgeInsets(top: Space.small, left: 11, bottom: Space.small, right: 11)
        static let groupGap = Space.small
        static let messageGap = Space.xxs
        static let statusGap = Space.small
        static let statusTrailing = Space.medium
        static let statusBottom: CGFloat = 5
        static let ticksSize = CGSize(width: 13, height: 11)
        static let dateHeight: CGFloat = 22
        static let dateRowHeight: CGFloat = 34
        static let dateHorizontalInset = Space.small
        static let estimatedMessageHeight: CGFloat = 60
        static let bottomProximity: CGFloat = 80
        static let typingDot: CGFloat = 6
        static let approvalMinimumWidth: CGFloat = 200

        static func bubbleWidth(for width: CGFloat) -> CGFloat {
            min(bubbleMaximumWidth, floor(width * bubbleFraction))
        }

        enum Navigation {
            static let height: CGFloat = 44
            static let glassHeight: CGFloat = 40
            static let compactHeight: CGFloat = 32
            static let compactGlassHeight: CGFloat = 28
            static let avatar: CGFloat = 28
            static let titleWidth: CGFloat = 184
            static let titleHorizontalInset = Space.regular
            static let minimumTitleWidth: CGFloat = 96
            static let compactTitleWidth: CGFloat = 120
        }

        enum Banner {
            static let minimumHeight: CGFloat = 44
            static let maximumTextLines = 2
            static let maximumWidth: CGFloat = 440
            static let verticalInset = Space.small
            static let horizontalInset = Space.regular
        }

        enum Attachment {
            static let columns: CGFloat = 3
            static let gap = Space.xxs
            static let stripInsets = NSDirectionalEdgeInsets(
                top: Space.small, leading: Space.medium, bottom: Space.small, trailing: Space.medium)
        }

        enum Refresh {
            static let releaseDistance: CGFloat = 100
        }

        enum TabBar {
            static let height: CGFloat = 64
            static let maximumWidth: CGFloat = 360
            static let sideInset = Space.page
            static let bottomGap = Space.medium
            static let selectionInset = Space.small
            static let iconBox: CGFloat = 24
            static let titleGap = Space.xxs
            static let contentClearance = Space.medium
        }

        // Telegram-iOS 871072ba, ChatTextInputPanelNode (17pt font, compact width).
        // Text is 31pt high with 1pt internal insets; the panel adds 6pt per side.
        enum Composer {
            static let fieldHeight: CGFloat = 33
            static let verticalInset = Space.small
            static let sideInset: CGFloat = 42
            static let actionWidth: CGFloat = 44
            static let attachmentWidth: CGFloat = 40
            static let sendDiameter: CGFloat = 33
            static let panelHeight = fieldHeight + verticalInset * 2
            static let maximumFieldHeight: CGFloat = 132
            static let borderInset: CGFloat = 2
            static let loginWidth: CGFloat = 100
            static let textInsets = UIEdgeInsets(top: 5.5, left: 13, bottom: 6.5, right: 13)
        }

        enum Login {
            static let maximumWidth: CGFloat = 380
            static let maximumTopInset: CGFloat = 64
            static let bottomInset: CGFloat = 60
            static let compactHeight: CGFloat = 570
            static let narrowWidth: CGFloat = 350
            static let markSize: CGFloat = 36
            static let headingTracking: CGFloat = -0.5
            static let focusBorder: CGFloat = 1.5
            static let focusHalo: CGFloat = 3
            static let bodyLineHeight: CGFloat = 1.35
            static let headingLineHeight: CGFloat = 1.25
            static let noticeLineHeight: CGFloat = 1.45
        }

        /// Intrinsic vector geometry, scaled as a unit rather than used as
        /// unrelated layout measurements by individual screens.
        enum Drawing {
            static let tailStart: CGFloat = 14
            static let tailTip = CGPoint(x: 4, y: -1)
            static let tailControl1 = CGPoint(x: 0, y: -6)
            static let tailControl2 = CGPoint(x: 1, y: -4)
            static let tailInner = CGPoint(x: -5, y: -2)
            static let tailInnerControl = CGPoint(x: 2, y: 1)
            static let tailEnd: CGFloat = 12
            static let tailEndControl: CGFloat = 8
            static let ticksCanvas = CGSize(width: 16, height: 11)
            static let waveBars = 46
            static let waveWidth: CGFloat = 319
            static let waveBarWidth = Space.xs
            static let waveGap: CGFloat = 3
        }
    }

    enum Effect {
        static let chatBarOpacity: CGFloat = 0.35
        static let bubbleShadow: Float = 0.07
        static let controlShadow: Float = 0.08
        static let shadowRadius = Space.xs
        static let shadowOffset = CGSize(width: 0, height: Space.xxs)
        static let disabledAlpha: CGFloat = 0.4
    }

    private static func dyn(_ light: UInt32, _ dark: UInt32) -> UIColor {
        UIColor { trait in
            trait.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light)
        }
    }
    private static func dynAlpha(_ light: UInt32, _ lightA: CGFloat,
                                 _ dark: UInt32, _ darkA: CGFloat) -> UIColor {
        UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(hex: dark).withAlphaComponent(darkA)
                : UIColor(hex: light).withAlphaComponent(lightA)
        }
    }

    static let accent = dyn(0x007AFF, 0x52A8FF)
    static let primaryFill = dyn(0x007AFF, 0x147DEB)
    static let primaryPressed = dyn(0x0062CC, 0x1266BF)
    static let bg = UIColor.systemBackground
    static let bgGrouped = UIColor.systemGroupedBackground
    static let groupedCell = UIColor.secondarySystemGroupedBackground
    static let bgChat = dyn(0xE1EBF1, 0x101A24)
    static let chatFade = dyn(0xCEE1DE, 0x152737)
    static let cellPress = dyn(0xE5EBF1, 0x34343A)
    static let text = UIColor.label
    static let text2 = UIColor.secondaryLabel
    static let text3 = UIColor.tertiaryLabel
    static let sep = UIColor.separator
    static let navBg = dynAlpha(0xFCFCFD, 0.74, 0x191A1D, 0.78)
    static let field = UIColor.secondarySystemBackground
    static let bubbleIn = dyn(0xFFFFFF, 0x223242)
    static let bubbleOut = dyn(0xE0FBD3, 0x28577F)
    static let metaIn = dyn(0x707C86, 0xA4B4C4)
    static let metaOut = dyn(0x398346, 0xBCDEFF)
    static let inlineBtn = dynAlpha(0xFFFFFF, 0.78, 0x30475E, 0.88)
    static let datePill = dynAlpha(0x385365, 0.58, 0x080F16, 0.55)
    static let ok = UIColor.systemGreen
    static let warn = UIColor.systemOrange
    static let danger = UIColor.systemRed
    static let badgeMuted = dyn(0xA0A9B2, 0x646E7A)
    static let barTrack = dynAlpha(0x787880, 0.20, 0x787880, 0.32)
    static let sheetBg = dyn(0xF2F2F7, 0x17171A)
    static let sheetCell = dyn(0xFFFFFF, 0x27272B)
    static let toastBg = dynAlpha(0x28282A, 0.92, 0x3A3A3C, 0.95)
    static let markBg = dynAlpha(0xFFCC00, 0.55, 0xFFCC00, 0.40)
    static let photoMetaBg = UIColor.black.withAlphaComponent(0.45)
    static let scrollBtnBg = dynAlpha(0xFFFFFF, 0.92, 0x2C2C2E, 0.92)
    static let composerBg = dynAlpha(0xFFFFFF, 0.86, 0x363C45, 0.88)
    static let glassFill = dynAlpha(0xFFFFFF, 0.44, 0x223242, 0.46)
    static let glassStroke = dynAlpha(0xFFFFFF, 0.70, 0x8DABC4, 0.22)
    static let tabSelection = dynAlpha(0x007AFF, 0.12, 0x52A8FF, 0.22)

    @MainActor static func round(_ view: UIView, radius: CGFloat = Layout.groupRadius) {
        view.layer.cornerCurve = .continuous
        view.layer.cornerRadius = radius
        view.clipsToBounds = true
    }

    @MainActor static func styleField(_ field: UITextField) {
        field.font = Font.body
        field.textColor = text
        field.tintColor = accent
        field.backgroundColor = sheetCell
        field.clearButtonMode = .whileEditing
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: Layout.pageInset, height: 1))
        field.leftViewMode = .always
        field.heightAnchor.constraint(equalToConstant: Layout.actionHeight).isActive = true
        round(field)
    }

    @MainActor static func alert(title: String, message: String? = nil) -> UIAlertController {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.view.tintColor = accent
        return alert
    }

    static let avatarGradients: [(UInt32, UInt32)] = [
        (0xFF885E, 0xFF516A), (0xFFCD6A, 0xFFA85C), (0x82B1FF, 0x665FFF),
        (0xA0DE7E, 0x54CB68), (0x53EDD6, 0x28C9B7), (0x72D5FD, 0x2A9EF1),
        (0xE0A2F3, 0xD669ED),
    ]

    static func avatarGradientIndex(id: String) -> Int {
        var hash: Int32 = 0
        for unit in id.utf16 {
            hash = (hash &<< 5) &- hash &+ Int32(unit)
        }
        return Int(abs(Int64(hash)) % 7)
    }
}

final class InsetLabel: UILabel {
    private let insets: UIEdgeInsets

    init(insets: UIEdgeInsets) {
        self.insets = insets
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines lines: Int) -> CGRect {
        let rect = super.textRect(forBounds: bounds.inset(by: insets), limitedToNumberOfLines: lines)
        return rect.inset(by: UIEdgeInsets(top: -insets.top, left: -insets.left,
                                           bottom: -insets.bottom, right: -insets.right))
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }
}

class PressButton: UIButton {
    var pressedFill: UIColor?
    private var restingFill: UIColor?

    override var isHighlighted: Bool {
        didSet {
            guard oldValue != isHighlighted else { return }
            if isHighlighted { restingFill = backgroundColor }
            let duration = UIAccessibility.isReduceMotionEnabled || isHighlighted ? 0 : 0.18
            UIView.animate(withDuration: duration, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                if let fill = self.pressedFill {
                    self.backgroundColor = self.isHighlighted ? fill : self.restingFill
                } else {
                    self.alpha = self.isHighlighted ? 0.62 : 1
                }
            }
        }
    }
}

/// A navigation title is laid out by UINavigationBar using its fitting size.
/// A UIButton without a title/image otherwise shrinks to its arranged labels,
/// even when its initial frame is 44pt high.
final class NavigationTitleButton: PressButton {
    var preferredWidth = Theme.Layout.Navigation.titleWidth {
        didSet {
            if preferredWidth != oldValue { invalidateIntrinsicContentSize() }
        }
    }
    var preferredHeight = Theme.Layout.Navigation.height {
        didSet {
            if preferredHeight != oldValue { invalidateIntrinsicContentSize() }
        }
    }

    override var intrinsicContentSize: CGSize {
        CGSize(width: preferredWidth, height: preferredHeight)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = size.width > 0 ? min(preferredWidth, size.width) : preferredWidth
        return CGSize(width: width, height: preferredHeight)
    }
}

/// One material treatment for navigation controls and the composer field.
final class GlassSurfaceView: UIVisualEffectView {
    var maximumCornerRadius: CGFloat = .greatestFiniteMagnitude
    init() {
        super.init(effect: UIBlurEffect(style: .systemThinMaterial))
        isUserInteractionEnabled = false
        clipsToBounds = true
        layer.cornerCurve = .continuous
        contentView.backgroundColor = Theme.glassFill
        updateStroke()
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = min(bounds.height / 2, maximumCornerRadius)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        updateStroke()
    }

    private func updateStroke() {
        layer.borderWidth = Theme.Layout.pixel
        layer.borderColor = Theme.glassStroke.resolvedColor(with: traitCollection).cgColor
    }

    /// A capsule for UIKit's native back item. Keeping the native item also
    /// preserves its edge-swipe transition and navigation accessibility.
    static func navigationButtonImage(traits: UITraitCollection, compact: Bool) -> UIImage {
        let side = compact ? Theme.Layout.Navigation.compactGlassHeight : Theme.Layout.Navigation.glassHeight
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            let rect = CGRect(x: 0, y: 0, width: side, height: side)
                .insetBy(dx: Theme.Layout.pixel, dy: Theme.Layout.pixel)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: side / 2)
            Theme.glassFill.resolvedColor(with: traits).setFill()
            path.fill()
            Theme.glassStroke.resolvedColor(with: traits).setStroke()
            path.lineWidth = Theme.Layout.pixel
            path.stroke()
        }
        let inset = side / 2 - Theme.Space.hairline
        return image.resizableImage(withCapInsets: UIEdgeInsets(top: inset, left: inset,
                                                               bottom: inset, right: inset))
    }
}

/// Keep the visible disc independent of UIButton's configuration/background
/// sizing. Send and stop always share the same 33pt disc and 44pt hit area.
final class ComposerActionButton: UIButton {
    private let disc = UIView()
    private let glyph = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        disc.isUserInteractionEnabled = false
        disc.backgroundColor = Theme.primaryFill
        Theme.round(disc, radius: Theme.Layout.Composer.sendDiameter / 2)
        glyph.isUserInteractionEnabled = false
        glyph.tintColor = .white
        glyph.contentMode = .center
        disc.addSubview(glyph)
        addSubview(disc)
        disc.translatesAutoresizingMaskIntoConstraints = false
        glyph.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            disc.widthAnchor.constraint(equalToConstant: Theme.Layout.Composer.sendDiameter),
            disc.heightAnchor.constraint(equalTo: disc.widthAnchor),
            disc.centerXAnchor.constraint(equalTo: centerXAnchor),
            disc.centerYAnchor.constraint(equalTo: centerYAnchor),
            glyph.leadingAnchor.constraint(equalTo: disc.leadingAnchor),
            glyph.trailingAnchor.constraint(equalTo: disc.trailingAnchor),
            glyph.topAnchor.constraint(equalTo: disc.topAnchor),
            glyph.bottomAnchor.constraint(equalTo: disc.bottomAnchor),
        ])
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(stopping: Bool, expired: Bool) {
        let title = expired ? "重新登录" : nil
        setTitle(title, for: .normal)
        titleLabel?.font = Theme.Font.emphasis
        setTitleColor(Theme.accent, for: .normal)
        disc.isHidden = expired
        glyph.image = UIImage(systemName: stopping ? "stop.fill" : "arrow.up", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: stopping ? Theme.Icon.stop : Theme.Icon.send, weight: .semibold))
        // Stopping an in-flight request is an ordinary composer action.
        // Reserve destructive red for failed messages and destructive actions.
        disc.backgroundColor = Theme.primaryFill
        accessibilityLabel = expired ? "重新登录" : (stopping ? "停止等待" : "发送")
        accessibilityValue = stopping ? "生成中" : nil
    }

    override var isHighlighted: Bool {
        didSet { disc.alpha = isHighlighted ? 0.65 : 1 }
    }
}

/// Used inside chat layout as a row, and by other pages as a compact toast.
/// The close hit area stays 44pt while its visible glyph stays 16pt.
final class NoticeBannerView: UIView {
    private let label = UILabel()
    private let icon = UIImageView()
    private let close = UIButton(type: .system)
    var onClose: (() -> Void)?

    init(message: String, isError: Bool) {
        super.init(frame: .zero)
        backgroundColor = Theme.toastBg
        Theme.round(self, radius: Theme.Radius.control)
        label.text = message
        label.textColor = .white
        label.font = Theme.Font.caption
        label.numberOfLines = Theme.Layout.Banner.maximumTextLines
        label.lineBreakMode = .byTruncatingTail
        label.accessibilityIdentifier = "notice.message"
        icon.image = UIImage(systemName: isError ? "exclamationmark.circle" : "info.circle",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: Theme.Icon.banner))
        icon.tintColor = isError ? Theme.warn : .white
        icon.contentMode = .scaleAspectFit
        close.setImage(UIImage(systemName: "xmark", withConfiguration:
            UIImage.SymbolConfiguration(pointSize: Theme.Icon.banner, weight: .medium)), for: .normal)
        close.tintColor = .white
        close.accessibilityLabel = "关闭提示"
        close.accessibilityIdentifier = "notice.close"
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        for child in [icon, label, close] {
            addSubview(child)
            child.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.Banner.minimumHeight),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Layout.Banner.horizontalInset),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: Theme.Icon.banner),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: Theme.Space.medium),
            label.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Layout.Banner.verticalInset),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Layout.Banner.verticalInset),
            label.trailingAnchor.constraint(equalTo: close.leadingAnchor),
            close.trailingAnchor.constraint(equalTo: trailingAnchor),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: Theme.Layout.touchTarget),
            close.heightAnchor.constraint(equalTo: close.widthAnchor),
        ])
        accessibilityIdentifier = "notice.banner"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255,
                  green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255,
                  alpha: 1)
    }
}

/// Round gradient avatar with white semibold initial (TG style).
final class AvatarView: UIView {
    private let gradient = CAGradientLayer()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.addSublayer(gradient)
        label.textColor = .white
        label.textAlignment = .center
        addSubview(label)
        clipsToBounds = true
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(id: String, title: String, fontSize: CGFloat) {
        let pair = Theme.avatarGradients[Theme.avatarGradientIndex(id: id)]
        gradient.colors = [UIColor(hex: pair.0).cgColor, UIColor(hex: pair.1).cgColor]
        gradient.startPoint = CGPoint(x: 0.5, y: 0)
        gradient.endPoint = CGPoint(x: 0.5, y: 1)
        let trimmed = title.trimmingCharacters(in: .whitespaces)
        label.text = trimmed.first.map { String($0).uppercased() } ?? "H"
        label.font = .systemFont(ofSize: fontSize, weight: .semibold)
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gradient.frame = bounds
        layer.cornerRadius = bounds.width / 2
        label.frame = bounds
    }
}

enum Format {
    static func clock(_ ms: UInt64) -> String {
        if ms == 0 { return "" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func listTime(_ ms: UInt64) -> String {
        if ms == 0 { return "" }
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let cal = Calendar.current
        if cal.isDateInToday(date) { return clock(ms) }
        if cal.isDateInYesterday(date) { return "昨天" }
        let days = cal.dateComponents([.day], from: cal.startOfDay(for: date),
                                      to: cal.startOfDay(for: Date())).day ?? 0
        if days >= 2 && days <= 6 {
            let weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"]
            return weekdays[cal.component(.weekday, from: date) - 1]
        }
        let f = DateFormatter()
        if cal.component(.year, from: date) == cal.component(.year, from: Date()) {
            f.dateFormat = "M/d"
        } else {
            f.dateFormat = "yyyy/M/d"
        }
        return f.string(from: date)
    }

    static func datePill(_ ms: UInt64) -> String {
        let date = Date(timeIntervalSince1970: Double(ms) / 1000)
        let cal = Calendar.current
        if cal.isDateInToday(date) { return "今天" }
        if cal.isDateInYesterday(date) { return "昨天" }
        let f = DateFormatter()
        f.dateFormat = cal.component(.year, from: date) == cal.component(.year, from: Date())
            ? "M月d日" : "yyyy年M月d日"
        return f.string(from: date)
    }

    static func fileSize(_ bytes: Int) -> String {
        if bytes <= 0 { return "" }
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return String(format: "%.1f KB", Double(bytes) / 1024) }
        return String(format: "%.1f MB", Double(bytes) / 1048576)
    }

    static func fileExtLabel(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."), dot != name.index(before: name.endIndex) else {
            return "文件"
        }
        let ext = String(name[name.index(after: dot)...]).prefix(4).uppercased()
        return ext.isEmpty ? "文件" : ext
    }

    struct QuotaSegment {
        var text: String
        var remaining: Int?
    }

    static func quotaSegments(_ quota: QuotaDetail?) -> [QuotaSegment] {
        guard let quota else { return [] }
        var segments: [QuotaSegment] = []
        func segment(label: String, value: String, usedPercent: Int?) -> QuotaSegment {
            if let used = usedPercent {
                let remaining = 100 - min(100, max(0, used))
                return QuotaSegment(text: "\(label)剩 \(remaining)%", remaining: remaining)
            }
            return QuotaSegment(text: value.isEmpty ? label : "\(label) \(value)", remaining: nil)
        }
        segments.append(segment(label: quota.planLabel, value: quota.planValue,
                                usedPercent: quota.planUsedPercent))
        if let extraLabel = quota.extraLabel {
            segments.append(segment(label: extraLabel, value: quota.extraValue ?? "",
                                    usedPercent: quota.extraUsedPercent))
        }
        return segments
    }

    static func quotaSummary(_ quota: QuotaDetail?) -> String? {
        let segments = quotaSegments(quota)
        if segments.isEmpty { return nil }
        return segments.map(\.text).joined(separator: " · ")
    }

    static func minRemaining(_ quota: QuotaDetail?) -> Int? {
        quotaSegments(quota).compactMap(\.remaining).min()
    }

    static func accountTitle(_ account: Account) -> String {
        if !account.alias.trimmingCharacters(in: .whitespaces).isEmpty { return account.alias }
        if !account.email.isEmpty { return account.email }
        return "Hark"
    }
}

/// Toast: error persistent with close, notice auto-dismiss 2.5s.
enum Toast {
    private static weak var current: UIView?

    static func show(_ message: String, isError: Bool, in view: UIView) {
        DispatchQueue.main.async {
            current?.removeFromSuperview()
            let container = NoticeBannerView(message: message, isError: isError)
            container.onClose = { [weak container] in container?.removeFromSuperview() }
            view.addSubview(container)
            container.translatesAutoresizingMaskIntoConstraints = false
            let safe = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                container.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                container.topAnchor.constraint(equalTo: safe.topAnchor, constant: Theme.Space.small),
                container.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: Theme.Layout.pageInset),
                container.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -Theme.Layout.pageInset),
                container.widthAnchor.constraint(lessThanOrEqualToConstant: Theme.Layout.Banner.maximumWidth),
            ])
            container.alpha = 0
            if !UIAccessibility.isReduceMotionEnabled {
                container.transform = CGAffineTransform(translationX: 0, y: -Theme.Space.medium)
            }
            UIAccessibility.post(notification: .announcement, argument: message)
            UIView.animate(withDuration: 0.22) {
                container.alpha = 1
                container.transform = .identity
            }
            current = container
            if !isError {
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                    UIView.animate(withDuration: 0.2, animations: { container.alpha = 0 }) { _ in
                        container.removeFromSuperview()
                    }
                }
            }
        }
    }
}
