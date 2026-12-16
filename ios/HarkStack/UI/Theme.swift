import UIKit

/// TG reference: TelegramMessenger/Telegram-iOS, PresentationTheme and ChatPresentationData.
/// Hark's light/dark pairs build on docs/ui-spec.md §3, with stronger contrast for small text.
enum Theme {
    enum Font {
        static let heading = UIFont.systemFont(ofSize: 28, weight: .bold)
        static let sheetTitle = UIFont.systemFont(ofSize: 20, weight: .semibold)
        static let title = UIFont.systemFont(ofSize: 17, weight: .semibold)
        static let body = UIFont.systemFont(ofSize: 17)
        static let preview = UIFont.systemFont(ofSize: 15)
        static let emphasis = UIFont.systemFont(ofSize: 15, weight: .medium)
        static let detail = UIFont.systemFont(ofSize: 14)
        static let caption = UIFont.systemFont(ofSize: 13)
        static let badge = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        static let timestamp = UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    }

    enum Layout {
        @MainActor static let pixel = 1 / UIScreen.main.scale
        static let pageInset: CGFloat = 16
        static let groupRadius: CGFloat = 14
        static let sheetRadius: CGFloat = 22
        static let actionHeight: CGFloat = 52
        static let touchTarget: CGFloat = 44

        // TG ChatListItemNode: a single text column shared by both baselines and the separator.
        static let rowHeight: CGFloat = 72
        static let avatar: CGFloat = 54
        static let avatarInset: CGFloat = 12
        static let textInset = avatarInset + avatar + 12

        // TG ChatMessageBubbleItemNode: merge only the sender side of adjacent bubbles.
        static let bubbleFraction: CGFloat = 0.72
        static let bubbleEdge: CGFloat = 12
        static let bubbleRadius: CGFloat = 18
        static let joinedRadius: CGFloat = 6
        static let bubblePadding = UIEdgeInsets(top: 6, left: 12, bottom: 7, right: 12)
        static let groupGap: CGFloat = 8
        static let messageGap: CGFloat = 2

        // Telegram-iOS 871072ba, ChatTextInputPanelNode (17pt font, compact width).
        // Text is 31pt high with 1pt internal insets; the panel adds 6pt per side.
        enum Composer {
            static let fieldHeight: CGFloat = 33
            static let verticalInset: CGFloat = 6
            static let sideInset: CGFloat = 42
            static let actionWidth: CGFloat = 44
            static let attachmentWidth: CGFloat = 40
            static let sendDiameter: CGFloat = 33
            static let panelHeight = fieldHeight + verticalInset * 2
            static let textInsets = UIEdgeInsets(top: 5.5, left: 13, bottom: 6.5, right: 13)
        }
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

final class PressButton: UIButton {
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
            let container = UIView()
            container.backgroundColor = Theme.toastBg
            container.layer.cornerCurve = .continuous
            container.layer.cornerRadius = Theme.Layout.groupRadius
            container.layer.shadowColor = UIColor.black.cgColor
            container.layer.shadowOpacity = 0.08
            container.layer.shadowRadius = 10
            container.layer.shadowOffset = CGSize(width: 0, height: 6)
            let icon = UIImageView(image: UIImage(systemName: isError ? "exclamationmark.circle.fill" : "info.circle.fill"))
            icon.contentMode = .scaleAspectFit
            icon.tintColor = isError ? .systemOrange : .white
            icon.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(icon)
            let label = UILabel()
            label.text = message
            label.textColor = .white
            label.font = Theme.Font.preview
            label.numberOfLines = 0
            container.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            var constraints = [
                icon.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
                icon.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 20),
                icon.heightAnchor.constraint(equalToConstant: 20),
                label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
                label.topAnchor.constraint(equalTo: container.topAnchor, constant: 13),
                label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -13),
                container.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Layout.touchTarget),
            ]
            if isError {
                let close = UIButton(type: .system)
                close.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
                close.tintColor = UIColor.white.withAlphaComponent(0.8)
                close.accessibilityLabel = "关闭提示"
                close.addAction(UIAction { [weak container] _ in container?.removeFromSuperview() }, for: .touchUpInside)
                container.addSubview(close)
                close.translatesAutoresizingMaskIntoConstraints = false
                constraints += [
                    close.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 2),
                    close.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                    close.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    close.widthAnchor.constraint(equalToConstant: Theme.Layout.touchTarget),
                    close.heightAnchor.constraint(equalTo: close.widthAnchor),
                ]
            } else {
                constraints.append(label.trailingAnchor.constraint(
                    equalTo: container.trailingAnchor, constant: -14))
            }
            NSLayoutConstraint.activate(constraints)
            view.addSubview(container)
            container.translatesAutoresizingMaskIntoConstraints = false
            let safe = view.safeAreaLayoutGuide
            NSLayoutConstraint.activate([
                container.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
                container.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
                container.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: Theme.Layout.pageInset),
                container.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -Theme.Layout.pageInset),
                container.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            ])
            container.alpha = 0
            if !UIAccessibility.isReduceMotionEnabled {
                container.transform = CGAffineTransform(translationX: 0, y: -8)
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
