import UIKit

/// Telegram iOS light/dark palettes (from src/styles/00-tokens.css).
enum Theme {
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

    static let accent = dyn(0x007AFF, 0x3E88F7)
    static let accentPress = dyn(0x0062CC, 0x2F6FD0)
    static let bg = dyn(0xFFFFFF, 0x000000)
    static let bgGrouped = dyn(0xEFEFF4, 0x000000)
    static let bgChat = dyn(0xDBE4EC, 0x000000)
    static let cellPress = dyn(0xD9D9D9, 0x2C2C2E)
    static let text = dyn(0x000000, 0xFFFFFF)
    static let text2 = dyn(0x8E8E93, 0x8D8E93)
    static let text3 = dyn(0xC7C7CC, 0x48484A)
    static let sep = dyn(0xC8C7CC, 0x3D3D40)
    static let navBg = dynAlpha(0xF7F7F7, 0.86, 0x1D1D1D, 0.88)
    static let field = dyn(0xE9E9EB, 0x1C1C1E)
    static let bubbleIn = dyn(0xFFFFFF, 0x262628)
    static let bubbleOut = dyn(0xE1FFC7, 0x2B5278)
    static let metaIn = dyn(0x8E8E93, 0x8D8E93)
    static let metaOut = dyn(0x4FAE4E, 0x7DA8D3)
    static let inlineBtn = dynAlpha(0x000000, 0.18, 0xFFFFFF, 0.10)
    static let datePill = dynAlpha(0x000000, 0.20, 0xFFFFFF, 0.12)
    static let ok = UIColor(hex: 0x34C759)
    static let warn = UIColor(hex: 0xFF9500)
    static let danger = UIColor(hex: 0xFF3B30)
    static let badgeMuted = UIColor(hex: 0xB6B6BB)
    static let barTrack = dynAlpha(0x787880, 0.20, 0x787880, 0.32)
    static let sheetBg = dyn(0xF2F2F7, 0x1C1C1E)
    static let toastBg = dynAlpha(0x28282A, 0.92, 0x3A3A3C, 0.95)
    static let markBg = dynAlpha(0xFFCC00, 0.55, 0xFFCC00, 0.40)
    static let photoMetaBg = UIColor.black.withAlphaComponent(0.45)
    static let scrollBtnBg = dynAlpha(0xFFFFFF, 0.92, 0x2C2C2E, 0.92)
    static let composerBg = dynAlpha(0xF7F7F7, 0.92, 0x1D1D1D, 0.92)
    static let pinnedBg = dyn(0xF2F2F7, 0x1C1C1E)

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
            container.layer.cornerRadius = 18
            container.layer.shadowColor = UIColor.black.cgColor
            container.layer.shadowOpacity = 0.08
            container.layer.shadowRadius = 10
            container.layer.shadowOffset = CGSize(width: 0, height: 6)
            let label = UILabel()
            label.text = message
            label.textColor = .white
            label.font = .systemFont(ofSize: 14)
            label.numberOfLines = 0
            container.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            var constraints = [
                label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
                label.topAnchor.constraint(equalTo: container.topAnchor, constant: 9),
                label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -9),
            ]
            if isError {
                let close = UIButton(type: .system)
                close.setImage(UIImage(systemName: "xmark"), for: .normal)
                close.tintColor = .white
                close.accessibilityLabel = "关闭提示"
                close.addAction(UIAction { _ in container.removeFromSuperview() }, for: .touchUpInside)
                container.addSubview(close)
                close.translatesAutoresizingMaskIntoConstraints = false
                constraints += [
                    close.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
                    close.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
                    close.centerYAnchor.constraint(equalTo: container.centerYAnchor),
                    close.widthAnchor.constraint(equalToConstant: 20),
                ]
            } else {
                constraints.append(label.trailingAnchor.constraint(
                    equalTo: container.trailingAnchor, constant: -14))
            }
            NSLayoutConstraint.activate(constraints)
            view.addSubview(container)
            container.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
                container.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 54),
                container.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 16),
                container.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -16),
            ])
            container.alpha = 0
            container.transform = CGAffineTransform(translationX: 0, y: -8)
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
